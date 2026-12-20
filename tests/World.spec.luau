--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Scythe = require(ReplicatedStorage.Packages.Scythe)
const ECF = ReplicatedStorage.Packages.Sylith
const Systems = require(ECF.Systems)
const World = require(ECF.World)
const Entity = require(ECF.Entity)
const Component = require(ECF.Component)

const Test = Entity.Bind(Component.Define({
	Name = "Test",
	CreateState = function()
		return { Value = 10 }
	end,
}))

const function testSystems()
	const first = World.new(Entity.new, Entity.Destroy)
	const second = World.new(Entity.new, Entity.Destroy)
	const firstEntity = first:CreateEntity()
	const secondEntity = second:CreateEntity()
	const main = firstEntity:AddComponent(Test)
	const head = firstEntity:AddComponent(Test, "Head")
	firstEntity:Start()

	const scope = Scythe.scope()
	const stop = Systems.For(Test).Each(function(component, deltaTime)
		assert(deltaTime >= 0, "Negative delta")
		component.State.Value(function(value: number)
			return value + 1
		end)
	end)
	Scythe.add(scope, stop)
	const remote = secondEntity:AddComponent(Test)
	const skipped = secondEntity:AddComponent(Test, "Removed")
	secondEntity:RemoveComponent(Test, "Removed")
	secondEntity:Start()
	task.wait()
	task.wait()
	assert(main.State.Value() > 10 and head.State.Value() == main.State.Value(), "Missed a keyed instance")
	assert(remote.State.Value() == main.State.Value() and skipped.State.Value() == 10, "Wrong membership")

	first:Destroy()
	const frozen = main.State.Value()
	task.wait()
	task.wait()
	assert(main.State.Value() == frozen and remote.State.Value() > frozen, "World isolation failed")
	Scythe.destroy(scope)
	stop()
	const last = remote.State.Value()
	task.wait()
	task.wait()
	assert(remote.State.Value() == last, "Subscription was not released")
	second:Destroy()
end

const function testScopes()
	const world = World.new(Entity.new, Entity.Destroy)
	const entity = world:CreateEntity()
	const events: { string } = {}
	type Receiver = { read Root: { read Scope: Scythe.Scope } }
	const base = Entity.Bind(Component.Define({
		Name = "Scoped",
		Shared = {
			Init = function(self: Receiver)
				Scythe.add(self.Root.Scope, function()
					table.insert(events, "init cleanup")
				end)
			end,
			Destroy = function(self: Receiver)
				if Scythe.isAlive(self.Root.Scope) then
					table.insert(events, "destroy")
				end
			end,
		},
		Server = {},
	}))
	const child = Entity.Bind(Component.Define({ Name = "Child", Requires = { Base = base } }))
	const main = entity:AddComponent(base)
	const other = entity:AddComponent(base, "Other")
	assert(main.Scope ~= other.Scope, "Instances share a scope")
	assert(main.Scope == main.Shared.Root.Scope and main.Scope == main.Server.Root.Scope, "Wrong context")
	entity:RemoveComponent(base, "Other")
	assert(not Scythe.isAlive(other.Scope) and Scythe.isAlive(main.Scope), "Pre-start removal")
	table.clear(events)

	const dependent = entity:AddComponent(child)
	const nested = Scythe.add(dependent.Scope, Scythe.scope())
	Scythe.add(nested, function()
		table.insert(events, "nested")
	end)
	entity:Start()
	Scythe.add(main.Scope, function()
		table.insert(events, "last")
	end)

	-- GoodSignal rejects lookup of Connection.Destroy. Register a callback.
	local calls = 0
	const connection = entity.ComponentRemoved:Connect(function()
		calls += 1
	end)
	Scythe.add(main.Scope, function()
		connection:Disconnect()
	end)
	entity:RemoveComponent(base)
	assert(calls == 1, "Listener should see only the dependent removal")
	assert(table.concat(events, ",") == "nested,destroy,last,init cleanup", "Wrong cleanup order")
	assert(not Scythe.isAlive(nested) and not Scythe.isAlive(dependent.Scope), "Leaked child scope")
	assert(not Scythe.isAlive(main.Scope), "Leaked parent scope")

	const replacement = entity:AddComponent(base)
	assert(Scythe.isAlive(replacement.Scope) and not Scythe.isAlive(main.Scope), "Stale handle reused")
	world:Destroy()
	assert(not Scythe.isAlive(replacement.Scope), "World destruction leaked a scope")
end

const function testLifecycle()
	const world = World.new(Entity.new, Entity.Destroy)
	const events: { string } = {}
	const function hooks(label: string)
		return {
			Init = function()
				table.insert(events, label .. ".Init")
			end,
			Start = function()
				table.insert(events, label .. ".Start")
			end,
			Destroy = function()
				table.insert(events, label .. ".Destroy")
			end,
		}
	end
	const function expect(expected: string)
		const actual = table.concat(events, ",")
		assert(actual == expected, `Expected {expected}, got {actual}`)
		table.clear(events)
	end
	const base = Entity.Bind(Component.Define({
		Name = "Base",
		Shared = hooks("shared"),
		Server = hooks("server"),
		Client = hooks("client"),
	}))
	const child = Entity.Bind(Component.Define({
		Name = "Child",
		Requires = { Base = base },
		Shared = hooks("child"),
	}))
	const entity = world:CreateEntity()
	const root = entity:AddComponent(base)
	entity:AddComponent(child)
	assert(not entity:IsStarted(), "Eager start")
	expect("")
	entity:Start()
	entity:Start()
	assert(entity:IsStarted(), "Manual start failed")
	expect("shared.Init,server.Init,child.Init,shared.Start,server.Start,child.Start")
	entity:RemoveComponent(base)
	assert(root._destroyed, "Missing destroyed flag")
	expect("child.Destroy,server.Destroy,shared.Destroy")
	entity:AddComponent(base)
	expect("shared.Init,server.Init,shared.Start,server.Start")
	entity:Destroy()
	entity:Destroy()
	expect("server.Destroy,shared.Destroy")

	const early = world:CreateEntity()
	early:AddComponent(base)
	early:Destroy()
	early:Start()
	expect("server.Destroy,shared.Destroy")

	const nested = world:CreateEntity()
	nested:AddComponent(base)
	nested.ComponentRemoving:Connect(function()
		nested:Destroy()
	end)
	nested:RemoveComponent(base)
	expect("server.Destroy,shared.Destroy")

	const automatic = world:CreateEntity()
	automatic:AddComponent(base)
	automatic:AddComponent(child)
	automatic:RemoveComponent(child)
	expect("child.Destroy")
	task.wait()
	assert(automatic:IsStarted(), "Deferred start failed")
	expect("shared.Init,server.Init,shared.Start,server.Start")
	world:Destroy()
	expect("server.Destroy,shared.Destroy")
end

const function testDependencies()
	const world = World.new(Entity.new, Entity.Destroy)
	const entity = world:CreateEntity()
	const body = Entity.Bind(Component.Define({ Name = "Body" }))
	const character = Entity.Bind(Component.Define({
		Name = "Character",
		Requires = { Main = body, Arm = body, Health = Test },
		Shared = {},
	}))
	const boss = Entity.Bind(Component.Define({
		Name = "Boss",
		Requires = { Character = character },
		CreateState = function(props: { Level: number })
			return { Level = props.Level }
		end,
	}))

	assert(not pcall(function()
		entity:AddComponent(character)
	end), "Missing dependencies must fail")
	assert(not entity:HasComponent(body), "Created dependencies implicitly")
	const health = entity:AddComponent(Test, "Only")
	const main = entity:AddComponent(body, "Main")
	const arm = entity:AddComponent(body, "Arm")
	const spare = entity:AddComponent(body, "Spare")
	const foreign = world:CreateEntity():AddComponent(body)
	assert(not pcall(function()
		entity:AddComponent(character)
	end), "Ambiguous body accepted")
	assert(not pcall(function()
		entity:AddComponent(character, { Dependencies = { Main = main, Arm = foreign } })
	end), "Foreign component accepted")
	entity:RemoveComponent(body, "Spare")
	assert(not pcall(function()
		entity:AddComponent(character, { Dependencies = { Main = main, Arm = spare } })
	end), "Stale component accepted")
	assert(world._componentIndex:GetCount(character) == 0, "Failed add changed the index")

	const actor = entity:AddComponent(character, { Dependencies = { Main = main, Arm = arm } })
	assert(rawequal(actor.Dependencies.Main, main) and rawequal(actor.Dependencies.Arm, arm), "Wrong bodies")
	assert(rawequal(actor.Shared.Root.Dependencies.Health, health), "Automatic resolution failed")
	const enemy = entity:AddComponent(boss, { Props = { Level = 3 } })
	assert(enemy.Dependencies.Character.Dependencies.Health.State.Value() == 10, "Nested dependency")
	assert(entity:RemoveComponent(boss) and entity:HasComponent(character), "Removed a prerequisite")
	entity:AddComponent(boss, { Props = { Level = 5 } })

	const order: { string } = {}
	entity.ComponentRemoved:Connect(function(_, _, name)
		table.insert(order, name)
	end)
	entity:RemoveComponent(body, "Arm")
	assert(table.concat(order, ",") == "Boss,Character,Body", "Wrong cascade order")
	assert(entity:HasComponent(body, "Main") and entity:HasComponent(Test, "Only"), "Unrelated removal")
	assert(world._componentIndex:GetCount(boss) == 0, "Leaked index entry")
	entity:AddComponent(character)
	entity:AddComponent(boss, { Props = { Level = 1 } })
	table.clear(order)
	entity:RemoveComponent(body, "Main")
	assert(table.concat(order, ",") == "Boss,Character,Body", "Duplicate edge removal")
	world:Destroy()
end

const function testProps()
	const world = World.new(Entity.new, Entity.Destroy)
	const entity = world:CreateEntity()
	const body = Entity.Bind(Component.Define({
		Name = "Body",
		CreateState = function(props: { Size: number })
			return { Size = props.Size }
		end,
		Shared = {},
	}))
	const main = entity:AddComponent(body, { Props = { Size = 10 } })
	const arm = entity:AddComponent(body, { Key = "Arm", Props = { Size = 3 } })
	assert(main.Shared.Root.Props.Size == 10 and arm.State.Size() == 3, "Wrong props")
	assert(entity:GetComponent(body, "Arm") == arm, "Wrong component key")
	assert(entity:GetComponents(body).Arm.Props.Size == 3, "Missing saved props")
	assert(entity:RemoveComponent(body, "Arm"), "Cannot remove keyed component")
	assert(entity:HasComponent(body), "Default body should remain")

	const health = Entity.Bind(Component.Define({
		Name = "Health",
		CreateState = function(props: { Maximum: number }?)
			return { Current = if props then props.Maximum else 100 }
		end,
	}))
	assert(entity:AddComponent(health).State.Current() == 100, "Missing default")
	assert(entity:AddComponent(health, "Head").State.Current() == 100, "Legacy key")
	const extra = entity:AddComponent(health, { Key = "Extra", Props = { Maximum = 500 } })
	assert(extra.State.Current() == 500, "Missing override")
	world:Destroy()
end

const function testQuery()
	const world = World.new(Entity.new, Entity.Destroy)
	const boss = Entity.Bind(Component.Define({ Name = "Boss" }))
	const first = world:CreateEntity()
	const second = world:CreateEntity()
	const third = world:CreateEntity()
	first:AddComponent(Test)
	first:AddComponent(Test, "Head")
	second:AddComponent(Test)
	first:AddComponent(boss)
	third:AddComponent(boss)

	const index = world._componentIndex
	assert(index:GetCount(Test) == 2, "Count must count distinct entities")
	assert(not index:Remove(third.Id, Test), "Missing removal must be a no-op")
	assert(not index:Has(first.Id, { Name = "Missing" }), "Unknown component")
	const function checkIntersection()
		local count = 0
		for entityId, entity in world:Query(Test, boss) do
			assert(entityId == first.Id and entity == first, "Wrong intersection")
			count += 1
		end
		assert(count == 1, "Duplicate or missing entity")
	end

	checkIntersection()
	first:RemoveComponent(Test)
	checkIntersection()
	local count = 0
	for _, entity in world:Query(Test) do
		entity:Destroy()
		count += 1
	end
	assert(count == 2 and index:GetCount(Test) == 0, "Destroy during query")
	assert(index:GetCount(boss) == 1 and index:Has(third.Id, boss), "Unrelated membership changed")
	for _ in world:Query(boss, Test) do
		error("Missing component should give no matches")
	end
	world:Destroy()
end

return function()
	testSystems()
	testScopes()
	testLifecycle()
	testDependencies()
	testProps()
	testQuery()
	const world = World.new(Entity.new, Entity.Destroy)
	const events: { string } = {}
	const function record(event: string)
		table.insert(events, event)
	end

	world.EntityAdded:Connect(function(entityId)
		record(if world:GetEntity(entityId) then "added" else "early add")
	end)
	world.EntityRemoving:Connect(function(entityId)
		record(if world:GetEntity(entityId) then "removing" else "late removal")
		if world:DestroyEntity(entityId) then
			record("duplicate removal")
		end
	end)
	world.EntityRemoved:Connect(function(entityId)
		record(if world:GetEntity(entityId) == nil then "removed" else "early removal")
	end)
	world.Destroying:Connect(function()
		record("closing")
	end)
	world.Destroyed:Connect(function()
		record("closed")
	end)

	const entity = world:CreateEntity()
	const counts: { number } = {}
	const function recordCount()
		table.insert(counts, world._componentIndex:GetInstanceCount(entity.Id, Test))
	end
	entity.ComponentAdded:Connect(recordCount)
	entity.ComponentRemoved:Connect(recordCount)
	world.EntityRemoved:Connect(recordCount)
	entity.ComponentAdded:Connect(function(key, instance, name)
		if name == "Test" and entity:GetComponent(Test, key) == instance then
			record("+" .. key)
		end
	end)
	entity.ComponentRemoving:Connect(function(key, instance)
		if entity:GetComponent(Test, key) == instance then
			record("-" .. key)
		end
		if entity:RemoveComponent(Test, key) then
			record("duplicate component removal")
		end
	end)
	const removed: { [string]: unknown } = {}
	entity.ComponentRemoved:Connect(function(key, instance)
		removed[key] = instance
		if not entity:HasComponent(Test, key) then
			record("gone " .. key)
		end
	end)
	entity.Destroying:Connect(function()
		record("destroying")
		entity:Destroy()
	end)
	entity.Destroyed:Connect(function()
		record("destroyed")
	end)

	const main = entity:AddComponent(Test)
	const head = entity:AddComponent(Test, "Head")
	assert(rawequal(main.World, world) and rawequal(head.Entity, entity), "Wrong context")
	assert(entity:RemoveComponent(Test, "Head"), "Remove failed")
	assert(removed.Head == head and entity:HasComponent(Test), "Wrong component removed")
	entity:Destroy()
	entity:Destroy()
	assert(table.concat(counts, ",") == "1,2,1,0,0", "Stale counts during signals")
	assert(removed.Default == main and not world:GetEntity(entity.Id), "Stale reference")
	assert(not world:DestroyEntity(entity.Id), "Removed twice")
	const expected = "added,+Default,+Head,-Head,gone Head,removing,removed,destroying,-Default,gone Default,destroyed"
	assert(table.concat(events, ",") == expected, table.concat(events, ","))

	table.clear(events)
	const other = World.new(Entity.new, Entity.Destroy)
	const independent = other:CreateEntity()
	assert(independent.Id == 1 and entity.Id == 1, "IDs should be local")
	const second = world:CreateEntity()
	assert(rawequal(second._callbacks, entity._callbacks), "Expected shared callbacks")
	assert(not rawequal(second._callbacks, independent._callbacks), "Shared callbacks across worlds")
	independent:AddComponent(Test)
	second:AddComponent(Test)
	assert(world:DestroyEntity(second.Id) and second:IsDestroyed(), "Destroy by ID failed")
	const last = world:CreateEntity()
	last:AddComponent(Test)
	table.clear(world:GetEntities())
	world:Destroy()
	world:Destroy()
	assert(
		table.concat(events, ",") == "added,removing,removed,added,closing,removing,removed,closed",
		"Wrong world events"
	)
	assert(last:IsDestroyed() and next(world:GetEntities()) == nil, "World cleanup failed")
	assert(world._componentIndex:GetCount(Test) == 0, "Leaked component counts")
	assert(other._componentIndex:GetInstanceCount(independent.Id, Test) == 1, "Counts leaked across worlds")
	assert(not independent:IsDestroyed(), "World isolation failed")
	assert(not pcall(function()
		world:CreateEntity()
	end), "Created entity after destruction")
	other:Destroy()
end
