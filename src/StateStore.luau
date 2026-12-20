--!strict

const Scythe = require(script.Parent.Parent.Scythe)

type Fields = { [string]: unknown }
type Path = string | { string }
type Writer = (Path, unknown) -> ()
type Callback = (unknown, unknown) -> ()
type Listener = { path: Path, callback: Callback? }
type Bucket = { [Listener]: boolean }
type Storage = {
	data: Fields,
	mirror: boolean,
	write: Writer?,
	scope: Scythe.Scope?,
	listeners: { [string]: Bucket }?,
}

const stores: { [unknown]: Storage } = setmetatable({}, { __mode = "k" })
const State = {}

-- Keep returned snapshots immutable so writes cannot bypass replication.
const function immutable(value: unknown, visiting: { [unknown]: boolean }?): unknown
	assert(typeof(value) ~= "function", "State cannot store functions")
	if typeof(value) ~= "table" then
		return value
	end
	assert(getmetatable(value) == nil, "State values must be plain tables")
	const stack: { [unknown]: boolean } = visiting or {}
	assert(not stack[value], "Cyclic state value")
	stack[value] = true
	const copy: { [unknown]: unknown } = {}
	for key, child in value :: { [unknown]: unknown } do
		assert(key ~= "Changed", "Changed is reserved on state fields")
		copy[key] = immutable(child, stack)
	end
	stack[value] = nil
	return table.freeze(copy)
end

const function first(path: Path): string
	if typeof(path) == "string" then
		assert(path ~= "", "Expected a non-empty state field")
		return path
	end
	assert(typeof(path) == "table" and #path > 0, "Expected a non-empty state path")
	local count = 0
	for index, key in path do
		assert(
			typeof(index) == "number" and index >= 1 and index % 1 == 0 and index <= #path and typeof(key) == "string",
			"State paths must be arrays of strings"
		)
		count += 1
	end
	assert(count == #path, "Sparse state path")
	return path[1]
end

const function read(value: unknown, path: Path): unknown
	if typeof(path) == "table" then
		for index = 2, #path do
			if typeof(value) ~= "table" then
				return nil
			end
			value = (value :: Fields)[path[index]]
		end
	end
	return value
end

-- Only copy ancestors on the changed path. Siblings and previous values
-- stay immutable and can be safely handed to listeners.
const function replace(parent: unknown, path: { string }, index: number, value: unknown): unknown
	assert(typeof(parent) == "table", `Missing state branch '{path[index - 1]}'`)
	const fields = parent :: Fields
	const key = path[index]
	const child = if index == #path then value else replace(fields[key], path, index + 1, value)
	const copy = table.clone(fields)
	copy[key] = child
	return table.freeze(copy)
end

const function connect(store: Storage, key: string, path: Path, callback: Callback)
	assert(typeof(callback) == "function", "Changed requires a callback")
	const scope = store.scope
	assert(not scope or Scythe.isAlive(scope), "Component has been destroyed")
	const groups: { [string]: Bucket } = store.listeners or {}
	if not store.listeners then
		store.listeners = groups
		if scope then
			Scythe.add(scope, function()
				for _, bucket in groups do
					for entry in bucket do
						entry.callback = nil
					end
					table.clear(bucket)
				end
				table.clear(groups)
			end)
		end
	end
	const bucket: Bucket = groups[key] or {}
	groups[key] = bucket
	const entry: Listener = { path = path, callback = callback }
	bucket[entry] = true
	return function()
		entry.callback = nil
		bucket[entry] = nil
	end
end

const function update(store: Storage, path: Path, value: unknown)
	const key = first(path)
	const before = store.data[key]
	if read(before, path) == value then
		return value
	end
	const nextValue = immutable(value)
	const after = if typeof(path) == "table" and #path > 1 then replace(before, path, 2, nextValue) else nextValue
	-- A rejected network write must not mutate local data or fire listeners.
	if store.write then
		store.write(path, nextValue)
	end
	store.data[key] = after

	const bucket = store.listeners and store.listeners[key]
	if bucket and next(bucket) then
		for entry in table.clone(bucket) do
			const callback = entry.callback
			const previous = read(before, entry.path)
			const current = read(after, entry.path)
			if callback and current ~= previous then
				task.spawn(callback, current, previous)
			end
		end
	end
	return nextValue
end

const function access(store: Storage, path: Path, ...: unknown): unknown
	const count = select("#", ...)
	const key = first(path)
	const before = store.data[key]
	const current = read(before, path)
	if count == 0 then
		return current
	end

	assert(count == 1, "Expected zero or one state argument")
	assert(not store.mirror, "Replicated state is read-only on the client")
	local value = ...
	if typeof(value) == "function" then
		value = (value :: (unknown) -> unknown)(current)
		assert(rawequal(store.data[key], before), "State changed during update")
	end
	return update(store, path, value)
end

-- Cache paths, never snapshots. A saved child still follows parent replacements.
const function children(store: Storage, parent: Path?)
	const cache: Fields = {}
	return function(_, key: string): unknown
		assert(typeof(key) == "string" and key ~= "", "Expected a state field name")
		if parent and key == "Changed" then
			const path: Path = parent
			return function(callback: Callback)
				return connect(store, first(path), path, callback)
			end
		end
		if cache[key] == nil then
			local path: Path = key
			if parent then
				const keys = if typeof(parent) == "table" then table.clone(parent) else { parent }
				table.insert(keys, key)
				path = keys
			end
			const field = setmetatable(
				{},
				table.freeze({
					__index = children(store, path),
					__call = function(_, ...: unknown)
						return access(store, path, ...)
					end,
				})
			)
			cache[key] = table.freeze(field)
		end
		return cache[key]
	end
end

function State.new(initial: Fields, mirror: boolean, scope: Scythe.Scope?): unknown
	const data: Fields = {}
	for key, value in initial do
		assert(typeof(key) == "string" and key ~= "", "Invalid or reserved state field")
		data[key] = immutable(value)
	end
	const store: Storage = { data = data, mirror = mirror, write = nil, scope = scope, listeners = nil }
	const handle = table.freeze(setmetatable({}, table.freeze({ __index = children(store, nil) })))
	stores[handle] = store
	return handle
end

function State.Snapshot(handle: unknown): Fields
	return table.clone(stores[handle].data)
end

function State.Bind(handle: unknown, writer: Writer?)
	const store = stores[handle]
	assert(not store.mirror, "Cannot bind a client mirror as a writer")
	store.write = writer
end

function State.Apply(handle: unknown, key: Path, value: unknown)
	const store = stores[handle]
	assert(store.mirror, "Expected a client mirror")
	update(store, key, value)
end

return State
