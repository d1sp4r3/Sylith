--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const ECF = require(ReplicatedStorage.Packages.Sylith)

export type State = { Current: number, Maximum: number }
type Self = { read State: ECF.State<State> }

return {
	GetHealth = function(self: Self)
		return self.State.Current()
	end,
	IsAlive = function(self: Self)
		return self.State.Current() > 0
	end,
}
