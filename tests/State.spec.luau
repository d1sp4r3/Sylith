--!strict

const framework = game:GetService("ReplicatedStorage").Packages.Sylith
const ECF = require(framework)
const State = require(framework.State)

const Mana = ECF.Define({
	Name = "StateTest",
	CreateState = function()
		return {
			Alive = true,
			ManaData = { Current = 100, Maximum = 100 },
		}
	end,
}):Bind()

return function()
	const level = State.new({ Level = 1 }, false).Level
	local delta = 0
	level.Changed(function(value, previous)
		delta = value - previous
	end)
	const incremented: number = level(function(value: number)
		return value + 1
	end)
	assert(delta == 1 and incremented == 2 and level() == 2, "Incorrect update result")
	const world = ECF.CreateWorld("ECFStateTest")
	const entity = world:CreateEntity()
	const state = entity:AddComponent(Mana).State
	const current = state.ManaData.Current
	local calls, parentCalls, siblingCalls = 0, 0, 0
	local last, previous = 0, 0
	const disconnect = state.ManaData.Current.Changed(function(value, old)
		last = value
		previous = old
		calls += 1
	end)
	const disconnectParent = state.ManaData.Changed(function(value, old)
		assert(value.Current ~= old.Current, "Expected distinct immutable snapshots")
		parentCalls += 1
	end)
	state.ManaData.Maximum.Changed(function()
		siblingCalls += 1
	end)
	local savedCalls = 0
	current.Changed(function()
		savedCalls += 1
	end)

	const original = state.ManaData()
	assert(state.Alive(false) == false and state.Alive() == false, "False treated as a read")
	assert(
		state.Alive(function(value)
			return not value
		end),
		"Boolean update failed"
	)
	state.ManaData.Current(function(value: number)
		return value - 50
	end)
	assert(state.ManaData.Current() == 50 and original.Current == 100, "Invalid nested update")
	assert(calls == 1 and last == 50 and previous == 100, "Missing leaf event")
	assert(parentCalls == 1 and savedCalls == 1 and siblingCalls == 0, "Incorrect event routing")
	state.ManaData.Current(50)
	assert(calls == 1 and parentCalls == 1, "Duplicate event")
	state.ManaData({ Current = 70, Maximum = 100 })
	assert(calls == 2 and last == 70 and previous == 50 and siblingCalls == 0, "Parent replacement failed")
	assert(state.ManaData.Current() == 70, "Parent replacement lost child")
	disconnect()
	disconnect()
	disconnectParent()
	const result: number = current(function(value: number)
		return value - 10
	end)
	assert(result == 60 and state.ManaData.Current() == 60, "Saved child lost updated parent")
	assert(calls == 2 and parentCalls == 2 and savedCalls == 3, "Disconnect failed")
	assert(not pcall(function()
		state.ManaData.Current(function(_: number): number
			error("Rejected")
		end)
	end) and current() == 60, "Failed updater changed state")
	assert(entity:RemoveComponent(Mana), "Failed removal")
	state.ManaData.Current(25)
	assert(savedCalls == 3, "Removed component leaked a listener")
	world:Destroy()

	const mirrored = State.new({ ManaData = { Current = 88 } }, true)
	local transformed = false
	assert(not pcall(function()
		mirrored.ManaData.Current(function(value: number)
			transformed = true
			return value + 1
		end)
	end) and not transformed, "Mirror ran an updater")
	local received = false
	mirrored.ManaData.Current.Changed(function(value, old)
		received = value == 12 and old == 88
	end)
	State.Apply(mirrored, { "ManaData", "Current" }, 12)
	assert(received, "Replica changes did not notify listeners")
	assert(not pcall(function()
		mirrored.ManaData.Current(5)
	end), "Client write allowed")
end
