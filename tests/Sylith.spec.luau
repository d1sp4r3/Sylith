--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Sylith = require(ReplicatedStorage.Packages.Sylith)

const Level = Sylith.Define({
	Name = "SylithLevelTest",
	CreateState = function()
		return { Level = 1 }
	end,
}):Bind()

return function()
	assert(Sylith.Version == "0.1.1", "Unexpected package version")
	const options: Sylith.WorldOptions = { Replicate = false }
	const world: Sylith.GameWorld = Sylith.CreateWorld("SylithEntryTest", options)
	assert(Sylith.GetWorld("SylithEntryTest") == world, "World registry mismatch")
	const state: Sylith.State<{ Level: number }> = world:CreateEntity():AddComponent(Level).State
	local delta = 0
	const disconnect = state.Level.Changed(function(value, previous)
		delta = value - previous
	end)
	state.Level(4)
	disconnect()
	assert(delta == 3 and state.Level() == 4, "Invalid state event")
	world:Destroy()
	assert(Sylith.GetWorld("SylithEntryTest") == nil, "World leaked")
end
