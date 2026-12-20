--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const ServerScriptService = game:GetService("ServerScriptService")
const ECF = ReplicatedStorage.Packages.Sylith
const Entity = require(ECF.Entity)
const World = require(ECF.World)
const Component = require(ECF.Component)
const Systems = require(ECF.Systems)
const HealthShared = require(ReplicatedStorage.Shared.features.components.Health.HealthShared)
const HealthServer = require(ServerScriptService.features.components.Health.HealthServer)

const Health = Component.Define({
	Name = "Health",
	Shared = HealthShared,
	CreateState = function(props: { Maximum: number }): HealthShared.State
		return { Current = props.Maximum, Maximum = props.Maximum }
	end,
})

const HealthClient = {}
function HealthClient.Ratio(self: { read State: Component.State<HealthShared.State> }): number
	return self.State.Current() / self.State.Maximum()
end

const serverDefinition = Health:WithServer(HealthServer)
const clientDefinition = Health:WithClient(HealthClient)
const Server = Entity.Bind(serverDefinition)
const Client = Entity.Bind(clientDefinition)

const function testDependencies()
	const base = Entity.Bind(Component.Define({ Name = "Base" }))
	const template = Component.Define({
		Name = "Dependent",
		Requires = { Base = base },
	})
	const dependent = Entity.Bind(template:WithServer({
		Read = function(self: { read Root: { read Key: string } })
			return self.Root.Key
		end,
	}))
	const world = World.new(Entity.new, Entity.Destroy)
	const entity = world:CreateEntity()
	const target = entity:AddComponent(base)
	const item = entity:AddComponent(dependent, "Extra")
	assert(rawequal(item.Dependencies.Base, target), "Dependency identity changed")
	assert(item.Server:Read() == "Extra", "Missing key")
	assert(entity:RemoveComponent(base) and not entity:HasComponent(dependent, "Extra"), "Cascade failed")
	world:Destroy()
end

const function missing(configuration: unknown, key: string): boolean
	return (configuration :: { [string]: unknown })[key] == nil
end

return function()
	testDependencies()
	assert(missing(Health.Config, "Server") and missing(Health.Config, "Client"), "Template was mutated")
	assert(missing(serverDefinition.Config, "Client"), "Leaked client methods")
	assert(missing(clientDefinition.Config, "Server"), "Leaked server methods")
	assert(rawequal(serverDefinition.Config.Shared, HealthShared), "Changed shared implementation")
	const serverWorld = World.new(Entity.new, Entity.Destroy)
	const clientWorld = World.new(Entity.new, Entity.Destroy)
	const entity = serverWorld:CreateEntity()
	const other = clientWorld:CreateEntity()
	const health = entity:AddComponent(Server, { Props = { Maximum = 100 } })
	const view = other:AddComponent(Client, { Props = { Maximum = 200 } })
	const second = entity:AddComponent(Server, { Key = "Head", Props = { Maximum = 100 } })
	health.Server:TakeDamage(25)
	assert(second.Shared:GetHealth() == 100, "Shared state between instances")
	assert(health.Shared:GetHealth() == 75, "Failed server specialization")
	assert(view.Client:Ratio() == 1 and view.Shared:GetHealth() == 200, "Failed client specialization")
	assert(
		rawequal(health.Server.Root.Entity, entity) and rawequal(view.Client.Root.World, clientWorld),
		"Lost context"
	)
	assert(health.Props.Maximum == 100 and view.Client.Root.Props.Maximum == 200, "Lost props")
	const stop = Systems.For(Server).Each(function(component, deltaTime)
		component.Server:Heal(deltaTime)
	end)
	stop()
	const found = entity:GetComponent(Server)
	assert(found and found.Shared:IsAlive(), "Missing typed component")
	serverWorld:Destroy()
	clientWorld:Destroy()
end
