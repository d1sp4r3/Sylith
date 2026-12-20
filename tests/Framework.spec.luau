--!strict

const framework = game:GetService("ReplicatedStorage").Packages.Sylith
const ECF = require(framework)
const World = require(framework.World)
const Entity = require(framework.Entity)
const Systems = require(framework.Systems)

const Mana = ECF.Define({
	Name = "Mana",
	CreateState = function(props: { Maximum: number })
		return { Current = props.Maximum }
	end,
}):Bind()
const Spell = ECF.Define({
	Name = "Spell",
	Requires = { Pool = Mana },
}):Bind()
const Other = ECF.Define({ Name = "Mana" }):Bind()

const function testCreationFailure()
	const function create(
		entityId: number,
		world: World.World<Entity.Entity>,
		callbacks: World.Callbacks
	): Entity.Entity
		if entityId == 1 then
			callbacks.ComponentAdded(entityId, Mana, "Default")
			world:CreateEntity()
			error("Constructor failed")
		end
		if entityId == 7 then
			local accepted = pcall(function()
				world:ImportEntity(entityId)
			end)
			assert(not accepted, "Reentrant import of the same ID succeeded")
		end
		return Entity.new(entityId, world, callbacks)
	end

	const world = World.new(create, Entity.Destroy)
	assert(not pcall(function()
		world:CreateEntity()
	end), "Failed constructor was accepted")
	assert(world._componentIndex:GetCount(Mana) == 0, "Failed constructor leaked index entries")
	assert(world:GetEntity(2) and world:CreateEntity().Id == 3, "Nested creation lost its ID")
	world:Destroy()
	const mirror = World.new(create, Entity.Destroy, "Negative")
	assert(mirror:ImportEntity(7).Id == 7, "Import failed")
	mirror:Destroy()
end

return function()
	testCreationFailure()
	const world = World.new(Entity.new, Entity.Destroy, "Negative")
	const entity = world:ImportEntity(7)
	const main = entity:AddComponent(Mana, { Props = { Maximum = 100 } })
	const extra = entity:AddComponent(Mana, { Key = "Extra", Props = { Maximum = 200 } })
	const spell = entity:AddComponent(Spell, { Dependencies = { Pool = extra } })
	const pool = spell.Dependencies.Pool.State
	pool.Current(function(current: number)
		return current - 40
	end)
	assert(main.State.Current() == 100 and extra.State.Current() == 160, "Wrong mana pool")
	assert(not entity:HasComponent(Other) and not entity:GetComponent(Other), "Aliased definition")
	assert(not entity:RemoveComponent(Other), "Deleted unrelated component")
	assert(not pcall(function()
		entity:AddComponent(Other)
	end), "Overwrote occupied key")
	entity:AddComponent(Other, "Local")
	assert(not entity:GetComponents(Mana).Local, "Mixed components in GetComponents")
	entity:RemoveComponent(Mana, "Extra")
	assert(not entity:HasComponent(Spell) and entity:HasComponent(Mana), "Wrong cascade")
	entity:RemoveComponent(Other, "Local")
	for _ in world:Query(Other) do
		error("Query matched on name alone")
	end

	const connection = world.EntityRemoved:Connect(function(entityId)
		world:ImportEntity(entityId):AddComponent(Mana, { Props = { Maximum = 50 } })
	end)
	world:DestroyEntity(7)
	connection:Disconnect()
	const replacement = assert(world:GetEntity(7), "Missing replacement")
	local count = 0
	for _, found in world:Query(Mana) do
		assert(found == replacement, "Returned stale entity")
		count += 1
	end
	assert(count == 1, "Old cleanup erased replacement index")

	replacement:Start()
	local fastUpdates, slowUpdates = 0, 0
	local release = false
	const stopSlow = Systems.For(Mana).Each(function()
		slowUpdates += 1
		while not release do
			task.wait()
		end
	end)
	const stopFast = Systems.For(Mana).Each(function()
		fastUpdates += 1
	end)
	for _ = 1, 5 do
		task.wait()
	end
	release = true
	stopFast()
	stopSlow()
	world:Destroy()
	assert(slowUpdates == 1 and fastUpdates >= 2, "Yielding system blocked other systems or overlapped")
end
