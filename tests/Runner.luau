--!strict

const RunService = game:GetService("RunService")
const Players = game:GetService("Players")
const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Sylith = require(ReplicatedStorage.Packages.Sylith)
const side = if RunService:IsServer() then "Server" else "Client"
const container = assert(script.Parent, "Missing test container")
const features = assert(container:WaitForChild("features", 10), "Missing test features")
const components = assert(features:WaitForChild("components", 10), "Missing test components")
Sylith.Start(ReplicatedStorage.Shared.features.components, components)
const deadline = os.clock() + 30
if RunService:IsServer() and not Sylith.GetWorld("Main") then
	Sylith.CreateWorld("Main", { Replicate = true })
end

while not Sylith.GetWorld("Main") or #Players:GetPlayers() == 0 do
	assert(os.clock() < deadline, `[Sylith {side}] Startup timed out`)
	task.wait()
end

const world = assert(Sylith.GetWorld("Main"), "Missing replicated world")
if RunService:IsServer() then
	const Health = require(game:GetService("ServerScriptService").features.components.Health.HealthComponent)
	const props: { Target: Instance, Callback: () -> (), Private: string } =
		{ Target = workspace, Callback = function() end, Private = "server only" }
	const health = world:CreateEntity():AddComponent(Health, { Props = props })
	assert(health.Props == props, "Local props lost")
	health.Server:TakeDamage(25)
else
	const template = require(ReplicatedStorage.Shared.features.components.Health.Health)
	type ClientHealth = typeof(template:Bind())
	const Health = assert(Sylith.ComponentRegistry.Get("Health"), "Unregistered Health") :: ClientHealth
	while true do
		const entity = world:GetEntity(1)
		const health = entity and entity:GetComponent(Health)
		if health and health.State.Current() == 75 then
			assert(health.Props == nil, "Server props leaked")
			assert(not pcall(function()
				health.State.Current(100)
			end), "Client modified replicated health")
			break
		end
		assert(os.clock() < deadline, "Missing replicated Health update")
		task.wait()
	end
	print("[Sylith Client] Replicated Health verified")
end

const suites = script:GetChildren()
table.sort(suites, function(first: Instance, second: Instance)
	return first.Name < second.Name
end)

local passed = 0
const loadSuite: (ModuleScript) -> () -> () = require
for _, suite in suites do
	assert(suite:IsA("ModuleScript"), "Expected a test module")
	const succeeded, message = xpcall(function()
		loadSuite(suite)()
		return true
	end, debug.traceback)
	if succeeded then
		passed += 1
	else
		warn(`[Sylith {side}] {suite.Name} failed: {message}`)
	end
end

const summary = `[Sylith {side}] {passed}/{#suites} passed`
assert(#suites > 0 and passed == #suites, summary)
print(summary)
