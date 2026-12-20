--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const framework = ReplicatedStorage.Packages.Sylith
const Entity = require(framework.Entity)
const World = require(framework.World)
const Registry = require(framework.ComponentRegistry)
const Replication = require(framework.Replication)
const Scythe = require(ReplicatedStorage.Packages.Scythe)
const Signal = require(ReplicatedStorage.Packages.Signal)
const Library = require(ReplicatedStorage.Packages.Replica)
const Replica = Library :: Library.ReplicaServer
const State = require(framework.State)
const Router = require(framework.NetworkRouter)
const token = Replica.Token(Replication.Token)
const worldToken = Replica.Token(Replication.WorldToken)
-- Replica 0.2.0 annotates the constructor with the token metatable instead of its instance.
const newReplica = (Replica.new :: unknown) :: (
	parameters: {
		Token: typeof(token),
		Tags: { World: string, EntityId: number? },
		Data: Replication.Data?,
	}
) -> typeof(Replica.FromId(0))

type ServerWorld = World.World<Entity.Entity>
type Root = {
	Network: unknown,
	Name: string,
	Key: string,
	State: unknown,
	Props: unknown,
	Dependencies: { [string]: unknown }?,
}

const ReplicationServer = {}
const attached: { [ServerWorld]: boolean } = {}

-- GoodSignal rejects unknown member reads, including Scythe's Destroy probe.
const function watch(scope: Scythe.Scope, connection: Signal.Connection)
	Scythe.add(scope, function()
		connection:Disconnect()
	end)
end

const function track(
	entity: Entity.Entity,
	name: string,
	parent: typeof(Replica.FromId(0)),
	scope: Scythe.Scope,
	audience: { [Player]: boolean }?
)
	const data: Replication.Data = { Components = {}, InstanceId = entity:GetInstanceId() }
	const replica = newReplica({
		Token = token,
		Tags = { World = name, EntityId = entity.Id },
		Data = data,
	})
	Scythe.add(scope, replica)
	const slotByInstance: { [unknown]: string } = {}
	local sequence = 0

	const function unbind(instance: unknown)
		const root = instance :: Root
		if root.Network then
			Router.Detach(root.Network)
		end
		const state = root.State
		if state then
			State.Bind(state, nil)
		end
	end

	const function add(instance: unknown): string?
		if slotByInstance[instance] then
			return slotByInstance[instance]
		end
		const definition = entity:GetDefinition(instance) :: Registry.Definition?
		if not definition or not definition.Replicated then
			return nil
		end
		assert(
			rawequal(Registry.Get(definition.Name), definition),
			`Register replicated component '{definition.Name}' before attaching it`
		)
		const root = instance :: Root
		local slots: { [string]: string }? = nil
		if root.Dependencies then
			const links: { [string]: string } = {}
			for slot, target in root.Dependencies do
				links[slot] = assert(add(target), `{root.Name}.{slot} requires a replicated component`)
			end
			slots = links
		end

		const record: Replication.Record = {
			Name = root.Name,
			Key = root.Key,
			State = if root.State then Replication.Copy(State.Snapshot(root.State)) else nil,
			Props = Replication.Copy(root.Props),
			Dependencies = slots,
		}
		sequence += 1
		const slotId = tostring(sequence)
		if root.Network then
			Router.Attach(root.Network, {
				Id = replica.Id,
				Slot = sequence,
				Owner = function()
					return entity.Owner
				end,
				Visible = function(candidate: Player)
					return (audience == nil or audience[candidate] == true)
						and Replica.ReadyPlayers[candidate] == true
						and not entity:IsDestroyed()
				end,
			})
		end
		slotByInstance[instance] = slotId
		replica:Set({ "Components", slotId }, record)
		if root.State then
			State.Bind(root.State, function(key, value)
				const path = { "Components", slotId, "State" }
				if typeof(key) == "string" then
					path[4] = key
				else
					table.move(key, 1, #key, 4, path)
				end
				replica:Set(path, Replication.Copy(value))
			end)
		end
		return slotId
	end

	Scythe.add(scope, function()
		for instance in slotByInstance do
			unbind(instance)
		end
	end)
	watch(
		scope,
		entity.ComponentAdded:Connect(function(_, instance)
			add(instance)
		end)
	)
	watch(
		scope,
		entity.ComponentRemoved:Connect(function(_, instance)
			const slotId = slotByInstance[instance]
			if slotId then
				unbind(instance)
				slotByInstance[instance] = nil
				replica:Set({ "Components", slotId }, nil)
			end
		end)
	)
	watch(
		scope,
		entity.BindingChanged:Connect(function()
			replica:Set({ "InstanceId" }, entity:GetInstanceId())
		end)
	)

	for _, instance in entity:GetAllComponents() do
		add(instance)
	end
	replica:SetParent(parent)
end

-- Snapshot the allowlist. Only an omitted audience means public.
const function makeAudience(recipients: (Player | { Player })?): { [Player]: boolean }?
	if recipients == nil then
		return nil
	end
	const audience: { [Player]: boolean } = {}
	const function include(player: Player)
		assert(typeof(player) == "Instance" and player:IsA("Player"), "Expected a Player")
		audience[player] = true
	end
	if typeof(recipients) == "table" then
		for index, player in recipients do
			assert(typeof(index) == "number" and index >= 1 and index % 1 == 0, "Expected an array of Players")
			include(player)
		end
	else
		include(recipients)
	end
	return audience
end

function ReplicationServer.Attach(world: ServerWorld, name: string, recipients: (Player | { Player })?): () -> ()
	const audience = makeAudience(recipients)
	assert(name ~= "" and not attached[world], "World already attached or invalid name")
	assert(not world:IsDestroyed(), "Cannot attach a destroyed world")
	const scope = Scythe.scope()
	const entities: { [number]: Scythe.Scope } = {}
	const parent = newReplica({ Token = worldToken, Tags = { World = name } })
	attached[world] = true

	const function remove(entityId: number)
		const current = entities[entityId]
		if current then
			entities[entityId] = nil
			Scythe.destroy(current)
		end
	end
	const function detach()
		if not Scythe.isAlive(scope) then
			return
		end
		attached[world] = nil
		Scythe.destroy(scope)
		for entityId in entities do
			remove(entityId)
		end
		parent:Destroy()
	end
	const function add(entityId: number)
		const entity = world:GetEntity(entityId)
		if entity and not entities[entityId] then
			const current = Scythe.scope()
			entities[entityId] = current
			const succeeded, message = pcall(track, entity, name, parent, current, audience)
			if not succeeded then
				remove(entityId)
				error(message, 0)
			end
		end
	end
	watch(scope, world.EntityAdded:Connect(add))
	watch(scope, world.EntityRemoved:Connect(remove))
	watch(scope, world.Destroying:Connect(detach))
	for entityId in world:GetEntities() do
		const succeeded, message = pcall(add, entityId)
		if not succeeded then
			detach()
			error(message, 0)
		end
	end
	if not audience then
		parent:Replicate()
	else
		const allowed = audience
		const readyConnection = Replica.NewReadyPlayer:Connect(function(ready: Player)
			if allowed[ready] and attached[world] and Scythe.isAlive(scope) then
				parent:Subscribe(ready)
			end
		end)
		Scythe.add(scope, function()
			readyConnection:Disconnect()
		end)
		for player in allowed do
			if Replica.ReadyPlayers[player] then
				parent:Subscribe(player)
			end
		end
	end
	return detach
end

return ReplicationServer
