--!strict

const Component = require(script.Parent.Component)
const StateStore = require(script.Parent.StateStore)
const Scythe = require(script.Parent.Parent.Scythe)

const State = {
	Apply = StateStore.Apply,
	Bind = StateStore.Bind,
	Snapshot = StateStore.Snapshot,
}

function State.new<T>(initial: T & { [string]: unknown }, mirror: boolean, scope: Scythe.Scope?): Component.State<T>
	return StateStore.new(initial, mirror, scope) :: Component.State<T>
end

return State
