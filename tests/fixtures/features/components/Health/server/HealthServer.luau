--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const ECF = require(ReplicatedStorage.Packages.Sylith)
const HealthShared = require(ReplicatedStorage.Shared.features.components.Health.HealthShared)
type Self = { read State: ECF.State<HealthShared.State> }

return {
	TakeDamage = function(self: Self, amount: number)
		self.State.Current(function(value: number)
			return math.max(0, value - amount)
		end)
	end,
	Heal = function(self: Self, amount: number)
		self.State.Current(function(value: number)
			return math.min(self.State.Maximum(), value + amount)
		end)
	end,
}
