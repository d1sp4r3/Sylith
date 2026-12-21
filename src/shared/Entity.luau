--!strict

const Scythe = require(script.Parent.Parent.Scythe)
const Signal = require(script.Parent.Parent.Signal)

const disconnectAll = (Signal.DisconnectAll :: unknown) :: <T...>(Signal.Signal<T...>) -> ()

const InstanceBinding = require(script.Parent.InstanceBinding)
const Systems = require(script.Parent.Systems)
const World = require(script.Parent.World)
const makeBind = require(script.Parent.makeBind)

const SIDE = if game:GetService("RunService"):IsServer() then "Server" else "Client"
const DEFAULT_KEY = "Default"

const Entity = {}
Entity.__index = Entity

type Component = unknown

type ComponentStorage = {
	[string]: {
		[string]: Component,
	},
}

type Requirements = { [string]: { read Name: string } }
type Dependencies = { [string]: Component }
type Entry = {
	scope: Scythe.Scope,
	name: string,
	key: string,
	definition: { read Name: string },
	dependencies: Dependencies?,
	dependents: { [Component]: boolean }?,
	removing: boolean,
	cleaned: boolean?,
}

type EntityData = {
	Id: number,
	Owner: Player?,
	World: World.World<Entity>,

	InstanceAdded: Signal.Signal<Instance>,
	BindingChanged: Signal.Signal<>,
	InstanceRemoved: Signal.Signal<Instance>,

	ComponentAdded: Signal.Signal<string, Component, string>,
	ComponentRemoving: Signal.Signal<string, Component, string>,
	ComponentRemoved: Signal.Signal<string, Component, string>,

	Destroying: Signal.Signal<>,
	Destroyed: Signal.Signal<>,

	_callbacks: World.Callbacks,
	_components: ComponentStorage,
	_entries: { [Component]: Entry },
	_pending: { Component },
	_starting: boolean,
	_started: boolean,
	_destroyed: boolean,
}

export type Entity = typeof(setmetatable({} :: EntityData, Entity))

export type BindOptions = InstanceBinding.Options

export type Context = {
	read Scope: Scythe.Scope,
	Entity: Entity,
	World: World.World<Entity>,
	Key: string,
}

type Lookup<TInstance> = {
	read Name: string,
	read Create: (never, ...never) -> TInstance,
}

type Factory<TContext, TInstance, TOptions...> = {
	read Name: string,
	read Requires: unknown,
	read Create: (TContext, TOptions...) -> TInstance,
}

const function new(entityId: number, world: World.World<Entity>, callbacks: World.Callbacks): Entity
	const data: EntityData = {
		Id = entityId,
		Owner = nil,
		World = world,

		InstanceAdded = Signal.new(),
		BindingChanged = Signal.new(),
		InstanceRemoved = Signal.new(),

		ComponentAdded = Signal.new(),
		ComponentRemoving = Signal.new(),
		ComponentRemoved = Signal.new(),

		Destroying = Signal.new(),
		Destroyed = Signal.new(),

		_callbacks = callbacks,
		_components = {},
		_entries = {},
		_pending = {},
		_starting = false,
		_started = false,
		_destroyed = false,
	}
	const self = setmetatable(data, Entity)
	task.defer(function()
		self:Start()
	end)
	return self
end

function Entity.GetAllComponents(self: Entity): { unknown }
	const result: { unknown } = {}
	for instance, entry in self._entries do
		if not entry.removing then
			table.insert(result, instance)
		end
	end
	return result
end

function Entity.GetDefinition(self: Entity, instance: unknown): unknown
	const entry = self._entries[instance]
	return if entry and not entry.removing then entry.definition else nil
end

function Entity.GetComponent<TInstance>(self: Entity, component: Lookup<TInstance>, key: string?): TInstance?
	const instances = self._components[component.Name]
	if not instances then
		return nil
	end
	const instance = instances[key or DEFAULT_KEY]
	if instance == nil or not rawequal(self._entries[instance].definition, component) then
		return nil
	end
	return instance :: TInstance
end

function Entity.HasComponent(self: Entity, component: { read Name: string }, key: string?): boolean
	const instances = self._components[component.Name]
	const instance = instances and instances[key or DEFAULT_KEY]
	return instance ~= nil and rawequal(self._entries[instance].definition, component)
end

function Entity.GetComponents<TInstance>(self: Entity, component: Lookup<TInstance>): { [string]: TInstance }
	const instances = self._components[component.Name]
	if not instances then
		return {}
	end
	const result: { [string]: TInstance } = {}
	for key, instance in instances do
		if rawequal(self._entries[instance].definition, component) then
			result[key] = instance :: TInstance
		end
	end
	return result
end

-- Only existing instances can be targets. Immutable links therefore always
-- point to older instances and cannot form cycles.
const function resolveDependencies(self: Entity, name: string, requires: unknown, overrides: unknown): Dependencies?
	if requires == nil then
		assert(overrides == nil, `{name} declares no dependencies`)
		return nil
	end
	assert(typeof(requires) == "table", "Requires must be a table")
	assert(overrides == nil or typeof(overrides) == "table", "Dependencies must be a table")
	const slots = requires :: Requirements
	const supplied = overrides :: Dependencies?
	if supplied then
		for slot in supplied do
			assert(slots[slot], `Unknown dependency '{name}.{slot}'`)
		end
	end

	const resolved: Dependencies = {}
	for slot, definition in slots do
		assert(typeof(slot) == "string" and typeof(definition) == "table", "Invalid Requires entry")
		local target = if supplied then supplied[slot] else nil
		if target == nil then
			const instances = self._components[definition.Name]
			if instances then
				for _, candidate in instances do
					const entry = self._entries[candidate]
					if entry and not entry.removing and rawequal(entry.definition, definition) then
						assert(target == nil, `Ambiguous dependency '{name}.{slot}', specify Dependencies.{slot}`)
						target = candidate
					end
				end
			end
		end
		assert(target ~= nil, `Missing dependency '{name}.{slot}' ({definition.Name}) on Entity #{self.Id}`)
		const entry = self._entries[target]
		assert(
			entry and not entry.removing and rawequal(entry.definition, definition),
			`Invalid dependency '{name}.{slot}', expected a live {definition.Name} on Entity #{self.Id}`
		)
		resolved[slot] = target
	end
	return table.freeze(resolved)
end

type Phase = "Init" | "Start" | "Destroy"

const function invoke(instance: Component, side: string, phase: Phase): boolean
	if typeof(instance) ~= "table" then
		return true
	end
	const root = instance :: { [string]: unknown }
	const implementation = root[side]
	if typeof(implementation) ~= "table" then
		return true
	end
	const method = (implementation :: { [string]: unknown })[phase]
	if method == nil then
		return true
	end
	const succeeded = xpcall(function()
		assert(typeof(method) == "function", `{phase} must be a function`)
		const callback = method :: (unknown) -> ()
		callback(implementation)
	end, function(message: unknown)
		warn(`[Sylith] {root.Name}[{root.Key}].{side}.{phase} failed: {debug.traceback(tostring(message), 2)}`)
	end)
	return succeeded
end

-- Scythe 1.2.2 pops before disposal and defaults to fail-fast. Resume
-- only while making progress so a throwing disposer cannot block removal.
const function releaseScope(scope: Scythe.Scope, name: string, key: string)
	while Scythe.isAlive(scope) do
		const count = Scythe.count(scope)
		if count == 0 then
			break
		end
		const succeeded, message = pcall(Scythe.clean, scope)
		if succeeded then
			break
		end
		warn(`[Sylith] {name}[{key}] cleanup failed: {message}`)
		if not Scythe.isAlive(scope) or Scythe.count(scope) >= count then
			break
		end
	end
	if Scythe.isAlive(scope) then
		const succeeded, message = pcall(Scythe.destroy, scope)
		if not succeeded then
			warn(`[Sylith] {name}[{key}] scope destruction failed: {message}`)
		end
	end
end

const function destroyInstance(instance: Component)
	if typeof(instance) == "table" then
		const root = instance :: { [string]: unknown }
		if root._destroyed == false then
			root._destroyed = true
		end
	end
	invoke(instance, SIDE, "Destroy")
	invoke(instance, "Shared", "Destroy")
end

const function removeComponent(self: Entity, name: string, key: string): boolean
	const instances = self._components[name]
	if not instances then
		return false
	end

	const instance = instances[key]
	if instance == nil then
		return false
	end

	const entry = self._entries[instance]
	if not entry then
		return false
	end
	if entry.removing and not self._destroyed then
		return false
	end
	const notify = not entry.removing
	entry.removing = true
	if entry.dependents then
		for child in entry.dependents do
			const dependent = self._entries[child]
			if dependent and not removeComponent(self, dependent.name, dependent.key) then
				entry.removing = false
				return false
			end
			if not self._entries[instance] then
				return true
			end
		end
	end
	Systems.Untrack(entry.definition, instance)
	if notify then
		self.ComponentRemoving:Fire(key, instance, name)
		if not self._entries[instance] then
			return true
		end
	end
	if not entry.cleaned then
		entry.cleaned = true
		destroyInstance(instance)
		releaseScope(entry.scope, name, key)
		if not self._entries[instance] then
			return true
		end
	end
	if entry.dependencies then
		for _, dependency in entry.dependencies do
			const parent = self._entries[dependency]
			if parent and parent.dependents then
				parent.dependents[instance] = nil
			end
		end
	end
	self._entries[instance] = nil
	instances[key] = nil
	if next(instances) == nil then
		self._components[name] = nil
	end
	-- Detach already removed this entity's entire index. Its ID may be reused.
	if not self._destroyed then
		self._callbacks.ComponentRemoved(self.Id, entry.definition, key)
	end
	self.ComponentRemoved:Fire(key, instance, name)
	return true
end

const function runPhase(self: Entity, instance: Component, phase: Phase)
	const entry = self._entries[instance]
	if not entry or entry.removing or self._destroyed then
		return
	end
	local succeeded = invoke(instance, "Shared", phase)
	if succeeded and self._entries[instance] == entry and not entry.removing and not self._destroyed then
		succeeded = invoke(instance, SIDE, phase)
	end
	if not succeeded and self._entries[instance] == entry then
		removeComponent(self, entry.name, entry.key)
	end
end

-- Dependencies already exist when a component is added. Insertion order
-- therefore starts prerequisites first. Hooks can append to the same queue.
const function flushPending(self: Entity)
	if self._starting or self._destroyed then
		return
	end
	self._starting = true
	const pending = self._pending
	local initialized = 0
	local started = 0
	while started < #pending and not self._destroyed do
		while initialized < #pending and not self._destroyed do
			initialized += 1
			runPhase(self, pending[initialized], "Init")
		end
		if not self._destroyed then
			started += 1
			runPhase(self, pending[started], "Start")
		end
	end
	if not self._destroyed then
		for _, instance in pending do
			const entry = self._entries[instance]
			if entry and not entry.removing then
				Systems.Track(entry.definition, instance)
			end
		end
	end
	table.clear(pending)
	self._starting = false
	self._started = not self._destroyed
end

function Entity.Start(self: Entity)
	if not self._started then
		flushPending(self)
	end
end

function Entity.IsStarted(self: Entity): boolean
	return self._started
end

const function createChecked<TInstance, TOptions...>(
	self: Entity,
	component: Factory<Context, TInstance, TOptions...>,
	context: Context & { Dependencies: Dependencies? },
	...: TOptions...
): TInstance
	const name = component.Name
	const instanceKey = context.Key
	const dependencies = context.Dependencies
	const componentInstance = component.Create(context, ...)
	assert(not self._destroyed, "Entity destroyed during component creation")
	assert(componentInstance ~= nil, `Component {name} returned nil`)

	-- A factory may yield or change the entity before it returns.
	assert(not self._components[name] or self._components[name][instanceKey] == nil, "Component key already occupied")
	assert(not self._entries[componentInstance], "Factory reused an existing component")
	if dependencies then
		for _, dependency in dependencies do
			const parent = self._entries[dependency]
			assert(parent and not parent.removing, "Dependency removed during creation")
		end
	end
	return componentInstance
end

function Entity.AddComponent<TInstance, TOptions...>(
	self: Entity,
	component: Factory<Context, TInstance, TOptions...>,
	...: TOptions...
): TInstance
	assert(not self._destroyed, "Entity is destroyed")

	const name = component.Name
	const firstArgument = (...) :: unknown
	local instanceKey = DEFAULT_KEY
	local overrides: unknown = nil

	if typeof(firstArgument) == "string" then
		instanceKey = firstArgument
	elseif firstArgument ~= nil then
		assert(typeof(firstArgument) == "table", "Expected a key or component options")
		const values = firstArgument :: { [string]: unknown }
		overrides = values.Dependencies
		const key = values.Key
		assert(key == nil or typeof(key) == "string", "Key must be a string")
		instanceKey = key or DEFAULT_KEY
	end

	assert(
		not self._components[name] or self._components[name][instanceKey] == nil,
		`Component '{name}' with key '{instanceKey}' already exists`
	)

	const dependencies = resolveDependencies(self, name, component.Requires, overrides)
	const context: Context & { Dependencies: Dependencies? } = {
		Scope = Scythe.scope(),
		Dependencies = dependencies,
		Entity = self,
		World = self.World,
		Key = instanceKey,
	}
	const succeeded, result = pcall(createChecked, self, component, context, ...)
	if not succeeded then
		releaseScope(context.Scope, name, instanceKey)
		error(result, 0)
	end
	const componentInstance = result :: TInstance
	if dependencies then
		for _, dependency in dependencies do
			const parent = self._entries[dependency]
			const children = parent.dependents or {}
			children[componentInstance] = true
			parent.dependents = children
		end
	end
	self._entries[componentInstance] = {
		scope = context.Scope,
		name = name,
		key = instanceKey,
		definition = component,
		dependencies = dependencies,
		dependents = nil,
		removing = false,
	}

	if not self._components[name] then
		self._components[name] = {}
	end

	self._components[name][instanceKey] = componentInstance
	table.insert(self._pending, componentInstance)
	self._callbacks.ComponentAdded(self.Id, component, instanceKey)
	self.ComponentAdded:Fire(instanceKey, componentInstance, name)

	if self._started then
		flushPending(self)
	end
	return componentInstance
end

function Entity.RemoveComponent(self: Entity, component: { read Name: string }, key: string?): boolean
	if self._destroyed then
		return false
	end
	return self:HasComponent(component, key) and removeComponent(self, component.Name, key or DEFAULT_KEY)
end

function Entity.IsDestroyed(self: Entity): boolean
	return self._destroyed
end

function Entity.Destroy(self: Entity)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self._started = false
	table.clear(self._pending)
	InstanceBinding.UnbindInstance(self)
	self._callbacks.Detach(self)
	self.Destroying:Fire()

	for name, instances in self._components do
		for key in instances do
			removeComponent(self, name, key)
		end
	end

	self.Owner = nil
	self.Destroyed:Fire()
	disconnectAll(self.BindingChanged)
	disconnectAll(self.InstanceAdded)
	disconnectAll(self.InstanceRemoved)
	disconnectAll(self.ComponentAdded)
	disconnectAll(self.ComponentRemoving)
	disconnectAll(self.ComponentRemoved)
	disconnectAll(self.Destroying)
	disconnectAll(self.Destroyed)
end

function Entity.BindToInstance(self: Entity, instance: Instance, options: BindOptions?): string
	return InstanceBinding.Bind(self, instance, options, function()
		self:Destroy()
	end)
end

function Entity.BindToInstanceId(self: Entity, instanceId: string): string
	return InstanceBinding.BindToInstanceId(self, instanceId)
end

function Entity.GetInstanceId(self: Entity): string?
	return InstanceBinding.GetInstanceId(self)
end

function Entity.GetInstance(self: Entity): Instance?
	return InstanceBinding.GetInstance(self)
end

function Entity.UnbindInstance(self: Entity): boolean
	return InstanceBinding.UnbindInstance(self)
end

return setmetatable({
	new = new,
	Bind = makeBind<<Context>>(),
}, { __index = Entity })
