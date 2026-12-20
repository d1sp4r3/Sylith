--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Health = require(ReplicatedStorage.Shared.features.components.Health.Health)

return Health:Bind()
