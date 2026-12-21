--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const ECF = require(ReplicatedStorage.Packages.Sylith)
const HealthShared = require(script.Parent.HealthShared)

return ECF.Define({
	Name = "Health",
	Shared = HealthShared,
	Replicated = true,
	CreateState = function(_props: { Target: Instance, Callback: () -> (), Private: string }?): HealthShared.State
		return { Current = 100, Maximum = 100 }
	end,
})
