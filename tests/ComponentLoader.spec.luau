--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const ServerScriptService = game:GetService("ServerScriptService")
const framework = ReplicatedStorage.Packages.Sylith
const ECF = require(framework)
const Entity = require(framework.Entity)
const World = require(framework.World)
const Systems = require(framework.Systems)
const Registry = ECF.ComponentRegistry
const Health = require(ServerScriptService.features.components.Health.HealthComponent)

const function testRegistry()
	const shared = ReplicatedStorage.Shared.features.components
	const server = ServerScriptService.features.components
	const entry = server.Health.HealthComponent
	ECF.Start(entry)
	ECF.Start(shared, server, entry)
	ECF.Start(shared, server)
	assert(Registry.Has("Health"), "Missing component")
	assert(rawequal(Registry.Get("Health"), Health), "Loader must preserve factory identity")
	Registry.Register(Health)
	const all = Registry.GetAll()
	all.Health = nil
	assert(Registry.Has("Health"), "GetAll exposed the registry")

	const duplicate = ECF.Define({ Name = "Health" }):Bind()
	const accepted = pcall(Registry.Register, duplicate)
	assert(not accepted and rawequal(Registry.Get("Health"), Health), "Duplicate replaced original")
end

const function testInvalidEntry()
	const folder = Instance.new("Folder")
	const invalid = ReplicatedStorage.Shared.features.components.Health.HealthShared:Clone()
	invalid.Name = "InvalidComponent"
	invalid.Parent = folder
	const direct = pcall(ECF.Start, invalid)
	assert(not direct, "A directly supplied module was skipped")
	const succeeded, message = pcall(ECF.ComponentLoader.Load, folder)
	folder:Destroy()
	assert(not succeeded and string.find(tostring(message), "InvalidComponent"), "Expected the invalid module path")
	assert(rawequal(Registry.Get("Health"), Health), "Failed load changed existing registration")
end

const function testTypes()
	const template = ECF.Define({
		Name = "RatioTest",
		CreateState = function(props: { Maximum: number })
			return { Maximum = props.Maximum }
		end,
		Requires = { Target = Health },
	})
	const Client = template:WithClient({
		Maximum = function(self: { read State: ECF.State<{ Maximum: number }> }): number
			return self.State.Maximum()
		end,
	})
	const world = World.new(Entity.new, Entity.Destroy)
	const entity = world:CreateEntity()
	const health = entity:AddComponent(Health)
	health.Server:TakeDamage(25)
	const item = entity:AddComponent(Client, { Props = { Maximum = 150 } })
	assert(item.Client:Maximum() == 150 and item.Props.Maximum == 150, "Lost client props")
	assert(rawequal(item.Client.Root.Entity, entity) and rawequal(item.World, world), "Lost context")
	assert(item.Dependencies.Target.Shared:GetHealth() == 75, "Lost dependency")
	const stop = Systems.For(Health).Each(function(component, deltaTime)
		component.Server:Heal(deltaTime)
	end)
	stop()
	const found = entity:GetComponent(Health)
	assert(found and found.Shared:IsAlive(), "Missing typed component")
	assert(entity:RemoveComponent(Health) and not entity:HasComponent(Client), "Cascade failed")
	world:Destroy()
end

return function()
	testRegistry()
	testInvalidEntry()
	testTypes()
end
