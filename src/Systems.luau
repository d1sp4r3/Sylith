--!strict

const RunService = game:GetService("RunService")

const Systems = {}

type Definition<T> = {
	read Name: string,
	read Create: (never, ...never) -> T,
}

type Subscription = {
	busy: boolean,
	bucket: Bucket,
	update: ((unknown, number) -> ())?,
	interval: number,
	elapsed: number,
	accumulated: number,
}

type Bucket = {
	members: { [unknown]: number },
	snapshot: { unknown }?,
	systems: { [Subscription]: boolean },
}

-- Index by the bound definition itself. Names and entity IDs can coincide
-- across worlds, and an entity can own several instances of one definition.
const buckets: { [unknown]: Bucket } = {}
const active: { [Subscription]: boolean } = {}
const batch: { Subscription } = {}
local connection: RBXScriptConnection? = nil
local frame = 0
local stepping = false

const function getBucket(definition: unknown): Bucket
	const existing = buckets[definition]
	if existing then
		return existing
	end
	const bucket: Bucket = { members = {}, systems = {}, snapshot = nil }
	buckets[definition] = bucket
	return bucket
end

const function report(message: unknown)
	warn(debug.traceback(`[Sylith] System update failed: {message}`, 2))
end

const function getMembers(bucket: Bucket): { unknown }
	const cached = bucket.snapshot
	if cached then
		return cached
	end
	const members: { unknown } = {}
	for instance in bucket.members do
		members[#members + 1] = instance
	end
	bucket.snapshot = members
	return members
end

const function runBatch(system: Subscription, update: (unknown, number) -> (), delta: number, tickId: number)
	const bucket = system.bucket
	for _, instance in getMembers(bucket) do
		if not system.update then
			break
		end
		const added = bucket.members[instance]
		if added and added < tickId then
			xpcall(update, report, instance, delta)
		end
	end
	system.busy = false
end

const function updateSystem(system: Subscription, deltaTime: number)
	const update = system.update
	if not update then
		return
	end
	system.elapsed += deltaTime
	system.accumulated += deltaTime
	if system.busy or system.elapsed < system.interval then
		return
	end
	-- At most one update per frame. Keep the cadence, pass actual elapsed time.
	const delta = system.accumulated
	system.accumulated = 0
	system.elapsed = if system.interval > 0 then system.elapsed % system.interval else 0

	system.busy = true
	task.spawn(runBatch, system, update, delta, frame)
end

const function step(deltaTime: number)
	if stepping then
		return
	end
	stepping = true
	frame += 1
	for system in active do
		table.insert(batch, system)
	end
	for _, system in batch do
		if active[system] then
			updateSystem(system, deltaTime)
		end
	end
	table.clear(batch)
	stepping = false
end

const function syncHeartbeat()
	if next(active) then
		if not connection then
			connection = RunService.Heartbeat:Connect(step)
		end
	elseif connection then
		connection:Disconnect()
		connection = nil
	end
end

function Systems.Track(definition: unknown, instance: unknown)
	const bucket = getBucket(definition)
	const first = next(bucket.members) == nil
	bucket.members[instance] = frame
	bucket.snapshot = nil
	if first then
		for system in bucket.systems do
			active[system] = true
		end
		syncHeartbeat()
	end
end

function Systems.Untrack(definition: unknown, instance: unknown)
	const bucket = buckets[definition]
	if not bucket or not bucket.members[instance] then
		return
	end
	bucket.members[instance] = nil
	bucket.snapshot = nil
	if not next(bucket.members) then
		for system in bucket.systems do
			active[system] = nil
			system.elapsed = 0
			system.accumulated = 0
		end
		if not next(bucket.systems) then
			buckets[definition] = nil
		end
		syncHeartbeat()
	end
end

const function register<T>(
	definition: Definition<T>,
	update: (component: T, deltaTime: number) -> (),
	interval: number?
): () -> ()
	const seconds = interval or 0
	assert(seconds >= 0 and seconds < math.huge, "Expected a finite nonnegative interval")
	const bucket = getBucket(definition)
	const system: Subscription = {
		busy = false,
		bucket = bucket,
		update = function(instance, deltaTime)
			update(instance :: T, deltaTime)
		end,
		interval = seconds,
		elapsed = 0,
		accumulated = 0,
	}
	bucket.systems[system] = true
	if next(bucket.members) then
		active[system] = true
		syncHeartbeat()
	end

	return function()
		if not system.update then
			return
		end
		system.update = nil
		active[system] = nil
		bucket.systems[system] = nil
		if not next(bucket.systems) then
			bucket.snapshot = nil
			if not next(bucket.members) then
				buckets[definition] = nil
			end
		end
		syncHeartbeat()
	end
end

-- Infer T from the definition before typechecking the callback.
function Systems.For<T>(definition: Definition<T>)
	return {
		Each = function(update: (component: T, deltaTime: number) -> (), interval: number?): () -> ()
			return register(definition, update, interval)
		end,
	}
end

return table.freeze(Systems)
