--!strict

const framework = script.Parent
const Entity = require(framework.Entity)
const World = require(framework.World)
const Registry = require(framework.ComponentRegistry)
const State = require(framework.State)
const Replication = require(framework.Replication)
type Connection = { Disconnect: (self: Connection) -> () }
type CleanupToken = { Destroy: (self: CleanupToken) -> () }
type Maid = { Add: (self: Maid, callback: () -> ()) -> CleanupToken }
type Mirror = {
	Id: number,
	Parent: Mirror?,
	Data: Replication.Data,
	Tags: { World: string, EntityId: number },
	Maid: Maid,
	IsActive: (self: Mirror) -> boolean,
	OnChange: (self: Mirror, listener: (string, { string }, unknown) -> ()) -> Connection,
}
type ClientApi = {
	OnNew: (token: string, listener: (Mirror) -> ()) -> Connection,
	RequestData: () -> (),
}
const Replica = (require(script.Parent.Parent.Replica) :: unknown) :: ClientApi

type ClientWorld = World.World<Entity.Entity>
type Root = { State: unknown }
type Mounted = { definition: Registry.Definition, key: string, root: Root }

const ReplicationClient = {}
local started = false

const function mount(
	entity: Entity.Entity,
	replicaId: number,
	slot: string,
	record: Replication.Record,
	components: { [string]: Mounted }
): Mounted
	const definition = Registry.Get(record.Name)
	assert(definition and definition.Replicated, `Missing replicated client component '{record.Name}'`)
	local dependencies: { [string]: Root }? = nil
	if record.Dependencies then
		const targets: { [string]: Root } = {}
		for dependencyName, dependencyId in record.Dependencies do
			targets[dependencyName] =
				assert(components[dependencyId], `Missing dependency '{dependencyName}' on {record.Name}`).root
		end
		dependencies = targets
	end
	-- Only this network boundary handles erased factories. The registry entry
	-- itself must be passed through for Requires and Systems identity checks.
	const factory = (definition :: unknown) :: {
		read Name: string,
		read Requires: unknown,
		read Create: (unknown, { [string]: unknown }) -> Root,
	}
	const options: { [string]: unknown } = {
		Key = record.Key,
		Props = Replication.Copy(record.Props),
		Dependencies = dependencies,
		_initialState = record.State,
		_address = { Id = replicaId, Slot = assert(tonumber(slot), "Invalid component slot") },
	}
	const root = entity:AddComponent(factory, options)
	return { definition = definition, key = record.Key, root = root }
end

const function bind(entity: Entity.Entity, instanceId: string?)
	if instanceId then
		entity:BindToInstanceId(instanceId)
	else
		entity:UnbindInstance()
	end
end

-- Each world has its own Replica. OnNew also replays existing replicas, so
-- either the parent or one of its children may reach this code first.
function ReplicationClient.Start(register: (string, ClientWorld) -> ())
	if started then
		return
	end
	started = true
	const worlds: { [Mirror]: ClientWorld } = {}

	const function ensureWorld(parent: Mirror): ClientWorld
		const existing = worlds[parent]
		if existing then
			return existing
		end
		const world = World.new(Entity.new, Entity.Destroy, "Negative")
		worlds[parent] = world
		parent.Maid:Add(function()
			worlds[parent] = nil
			world:Destroy()
		end)
		register(parent.Tags.World, world)
		return world
	end

	Replica.OnNew(Replication.WorldToken, function(parent: Mirror)
		if parent:IsActive() then
			ensureWorld(parent)
		end
	end)
	Replica.OnNew(Replication.Token, function(replica: Mirror)
		const parent = replica.Parent
		if not replica:IsActive() or not parent or not parent:IsActive() then
			return
		end
		const name = parent.Tags.World
		const world = ensureWorld(parent)
		if world:IsDestroyed() then
			return
		end
		const data: Replication.Data = replica.Data
		const entity = world:ImportEntity(replica.Tags.EntityId)
		const components: { [string]: Mounted } = {}
		const cleanup = replica.Maid:Add(function()
			entity:Destroy()
		end)

		type Change = { slotId: string, field: (string | { string })?, value: unknown }
		const function sync(change: Change)
			const slotId = change.slotId
			const item = components[slotId]
			const record = data.Components[slotId]
			if record and not item then
				components[slotId] = mount(entity, replica.Id, slotId, record, components)
			elseif item and not record then
				components[slotId] = nil
				entity:RemoveComponent(item.definition, item.key)
			elseif item and record and change.field then
				State.Apply(item.root.State, change.field, change.value)
			end
		end

		-- Serialise updates if an Init/Start hook yields. The server assigns
		-- increasing IDs after all dependencies have been added.
		const pending: { Change } = {}
		local busy = true
		const function apply(change: Change)
			if change.slotId == "" then
				bind(entity, data.InstanceId)
			else
				sync(change)
			end
		end
		const function run()
			local changeIndex = 1
			while changeIndex <= #pending and not entity:IsDestroyed() do
				const change = pending[changeIndex]
				changeIndex += 1
				const succeeded, message = pcall(apply, change)
				if not succeeded then
					warn(`[Sylith] Cannot mirror {name} #{entity.Id} slot '{change.slotId}': {message}`)
				end
			end
			table.clear(pending)
			busy = false
		end
		const changes = replica:OnChange(function(_, path, value)
			const field = if #path > 4 then table.move(path, 4, #path, 1, {}) else path[4]
			table.insert(pending, {
				slotId = if path[1] == "InstanceId" then "" else path[2],
				field = field,
				value = value,
			})
			if not busy then
				busy = true
				run()
			end
		end)
		entity.Destroying:Connect(function()
			changes:Disconnect()
			cleanup:Destroy()
		end)
		for slotId in data.Components do
			table.insert(pending, { slotId = slotId, value = nil })
		end
		table.sort(pending, function(firstChange: Change, secondChange: Change)
			return (tonumber(firstChange.slotId) :: number) < (tonumber(secondChange.slotId) :: number)
		end)
		table.insert(pending, 1, { slotId = "", value = nil })
		run()
	end)
	Replica.RequestData()
end

return ReplicationClient
