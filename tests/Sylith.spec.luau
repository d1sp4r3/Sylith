--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Sylith = require(ReplicatedStorage.Packages.Sylith)

const Methods = {}
type Self = Sylith.Self<{ Level: number }, typeof(Methods), { _offset: number }>
function Methods.Read(self: Self): number
	return self.State.Level() + self._offset
end
function Methods.Check(self: Self): number
	const context: Sylith.Context = self.Root
	const owner: Sylith.Entity = context.Entity
	const world: Sylith.World = context.World
	const scope: Sylith.Scope = context.Scope
	assert(owner.World == world and scope ~= nil, "Missing context")
	self._offset = 1
	return self:Read()
end

const Level = Sylith.Define({
	Name = "SylithLevelTest",
	Shared = Methods,
	CreateState = function()
		return { Level = 1 }
	end,
}):Bind()

return function()
	assert(Sylith.Version == "0.2.1", "Unexpected package version")
	const options: Sylith.WorldOptions = { Replicate = false }
	const world: Sylith.GameWorld = Sylith.CreateWorld("SylithEntryTest", options)
	assert(Sylith.GetWorld("SylithEntryTest") == world, "World registry mismatch")
	const level = world:CreateEntity():AddComponent(Level)
	assert(level.Shared:Check() == 2, "Self mismatch")
	const state: Sylith.State<{ Level: number }> = level.State
	const reference = Sylith.InstanceReference
	const object = Instance.new("Folder")
	object.Parent = workspace
	const id = reference.Acquire(object)
	assert(reference.GetId(object) == id and reference.Acquire(object) == id, "ID mismatch")
	reference.Release(object)
	assert(reference.Get(id) == object, "Premature release")
	object.Parent = nil
	assert(reference.Get(id) == nil, "Stale instance")
	object.Parent = workspace
	assert(reference.Get(id) == object, "Missing restored instance")
	reference.Release(object)
	assert(reference.Get(id) == nil and reference.GetId(object) == nil, "Reference leak")
	object:Destroy()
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
