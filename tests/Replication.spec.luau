--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const ServerScriptService = game:GetService("ServerScriptService")
const framework = ReplicatedStorage.Packages.Sylith
const ECF = require(framework)
const Entity = require(framework.Entity)
const World = require(framework.World)
const Replication = require(framework.Replication)
const State = require(framework.State)
const Health = require(ServerScriptService.features.components.Health.HealthComponent)

return function()
	const player = assert(game:GetService("Players"):GetPlayers()[1], "Play with a client")
	const automatic = ECF.CreateWorld("AudienceTest", { Replicate = true, Recipients = { player } })
	assert(not pcall(ECF.ReplicateWorld, "AudienceTest", nil), "Expected an already replicated world")
	automatic:Destroy()
	assert(not ECF.GetLocalWorld("AudienceTest"), "Destroyed world stayed registered")
	const private = ECF.CreateWorld("AudienceTest", { Replicate = false })
	ECF.ReplicateWorld("AudienceTest", {})()
	ECF.ReplicateWorld("AudienceTest", player)()
	ECF.ReplicateWorld("AudienceTest", { player, player })()
	private:Destroy()

	const sample = { Numbers = { 1, 2 }, Enabled = false }
	const copy = Replication.Copy(sample) :: typeof(sample)
	sample.Numbers[1] = 4
	assert(copy.Numbers[1] == 1 and not copy.Enabled, "Snapshot not isolated")
	assert(not pcall(Replication.Copy, { Private = workspace }), "Instance leaked")
	assert(not pcall(Replication.Copy, { [2] = 1 }), "Sparse array accepted")

	const mirror = World.new(Entity.new, Entity.Destroy, "Negative")
	const remote = mirror:ImportEntity(12)
	assert(mirror:ImportEntity(1).Id == 1 and mirror:CreateEntity().Id == -1, "ID collision")
	assert(mirror:GetEntity(12) == remote, "Remote entity missing")
	assert(not pcall(function()
		mirror:ImportEntity(12)
	end), "Duplicate entity accepted")
	mirror:Destroy()

	ECF.ComponentRegistry.Register(Health)
	const world = ECF.CreateWorld("ECFTest")
	const entity = world:CreateEntity()
	const health = entity:AddComponent(Health)
	health.Server:TakeDamage(5)
	assert(health.State.Current() == 95, "Offline state update failed")
	const detach = ECF.ReplicateWorld("ECFTest")
	const head = entity:AddComponent(Health, "Head")
	head.State.Current(42)
	assert(health.Shared:GetHealth() == 95 and head.Shared:GetHealth() == 42, "Wrong key changed")
	entity:RemoveComponent(Health, "Head")
	detach()
	detach()
	health.Server:Heal(5)
	assert(health.State.Current() == 100, "Local writes failed after detach")
	ECF.ReplicateWorld("ECFTest")
	world:Destroy()
	assert(not ECF.GetWorld("ECFTest"), "World cleanup failed")

	const original = { Level = 3 }
	const stats = State.new({ Pet = original, Alive = true }, false)
	original.Level = 10
	const pet = stats.Pet() :: { Level: number }
	assert(pet.Level == 3, "Initial state aliased")
	assert(not pcall(function()
		pet.Level = 20
	end), "Nested write bypassed Set")
	assert(table.isfrozen(stats), "Unprotected state")
	local updates = 0
	State.Bind(stats, function(field, value)
		assert(field == "Alive" and value == false, "Wrong update")
		updates += 1
	end)
	stats.Alive(false)
	stats.Alive(false)
	assert(updates == 1 and stats.Alive() == false, "Redundant write")
	State.Bind(stats, function()
		error("Rejected")
	end)
	assert(not pcall(function()
		stats.Alive(true)
	end) and stats.Alive() == false, "Update was not atomic")

	const mirrored = State.new({ Alive = true }, true)
	assert(not pcall(function()
		mirrored.Alive(false)
	end), "Client mutated mirror")
	State.Apply(mirrored, "Alive", false)
	assert(mirrored.Alive() == false, "Mirror did not update")
end
