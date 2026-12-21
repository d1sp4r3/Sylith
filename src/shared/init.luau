--!strict

--[[
	Sylith public API | Component guide and tested examples: ../README.md

	1. Define a template with Sylith.Define({ Name = "Example", CreateState = ... }).
	2. Return template:Bind(), :WithServer(methods) or :WithClient(methods)
	   from a *Component ModuleScript. Require that same module for lookups.
	3. Call Sylith.Start(componentFolder) on each side before creating entities.
	4. Use world:CreateEntity(), then entity:AddComponent(Example, options).
	   Options can contain Key, Props and Dependencies. The default key is "Default".

	Hooks run on Shared then the local side for Init and Start, in reverse for Destroy.
	Read self.State.Level(), write self.State.Level(value), and use self.Root.Scope
	for cleanup. Replicated components need Replicated = true and a published world.
	Client mirrors are read-only. Send requests via self.Root.Network.Packets.
]]

const Scythe = require(script.Parent.Scythe)
const Component = require(script.Component)
const Entity = require(script.Entity)

const World = require(script.World)
const Signal = require(script.Parent.Signal)
const isServer = game:GetService("RunService"):IsServer()

export type State<T> = Component.State<T>
export type Entity = Entity.Entity
export type World = World.World<Entity>
export type GameWorld = World
export type Context = Entity.Context
export type Scope = Scythe.Scope
export type Self<TState, TMethods, TPrivate = {}, TProps = unknown> = setmetatable<{
	read Root: Context & { read Props: TProps },
	read State: State<TState>,
} & TPrivate, { __index: TMethods }>

type Recipients = Player | { Player }
export type WorldOptions = {
	read Replicate: boolean?,
	read Recipients: Recipients?,
}

const localWorlds: { [string]: GameWorld } = {}
const mirrors: { [string]: GameWorld } = {}

const Sylith = {
	Version = "0.2.1",
	Systems = require(script.Systems),
	InstanceReference = require(script.InstanceReference),
	Network = require(script.Network),
	WorldAdded = Signal.new() :: Signal.Signal<string, GameWorld>,
	WorldRemoved = Signal.new() :: Signal.Signal<string, GameWorld>,
	ComponentRegistry = require(script.ComponentRegistry),
	ComponentLoader = require(script.ComponentLoader),
}

const function register(storage: { [string]: GameWorld }, name: string, world: GameWorld)
	assert(not storage[name], `Duplicate world '{name}'`)
	storage[name] = world
	world.Destroying:Connect(function()
		storage[name] = nil
		Sylith.WorldRemoved:Fire(name, world)
	end)
	Sylith.WorldAdded:Fire(name, world)
end

local clientStarted = false

--- Load bound component modules and start client replication once. Folders scan *Component descendants.
function Sylith.Start(...: Instance)
	Sylith.ComponentLoader.Load(...)
	if not isServer and not clientStarted then
		const client = require(script.ReplicationClient)
		client.Start(function(name, world)
			register(mirrors, name, world)
		end)
		clientStarted = true
	end
end

const function getReplicationServer()
	assert(isServer, "Only the server can replicate a world")
	return require(game:GetService("ServerScriptService").SylithServer.ReplicationServer)
end

--- Create a local world. Server options: Replicate = true, Recipients = player or an array of players.
function Sylith.CreateWorld(name: string, options: WorldOptions?): GameWorld
	const replicate = options ~= nil and options.Replicate == true
	const recipients = if options then options.Recipients else nil
	assert(replicate or recipients == nil, "Recipients requires Replicate = true")

	-- require can yield. Check uniqueness afterwards and publish only a ready world.
	const replication = if replicate then getReplicationServer() else nil
	assert(name ~= "" and not localWorlds[name], `Invalid or duplicate local world '{name}'`)
	const world = World.new(Entity.new, Entity.Destroy)
	if replication then
		replication.Attach(world, name, recipients)
	end
	register(localWorlds, name, world)
	return world
end

--- Publish an existing server world. Call the returned function to stop replication without destroying it.
function Sylith.ReplicateWorld(name: string, recipients: Recipients?): () -> ()
	const replication = getReplicationServer()
	const world = assert(localWorlds[name], `Unknown world '{name}'`)
	return replication.Attach(world, name, recipients)
end

--- Look up a world by name. A replicated mirror takes precedence over a local world.
function Sylith.GetWorld(name: string): GameWorld?
	return mirrors[name] or localWorlds[name]
end

--- Look up only worlds created on this side, excluding replicated mirrors.
function Sylith.GetLocalWorld(name: string): GameWorld?
	return localWorlds[name]
end

--- Create a template. Return :Bind(), :WithServer(methods) or :WithClient(methods) from the entry module.
function Sylith.Define<TConfig>(configuration: TConfig & { read Name: string })
	const template = Component.Define<<TConfig>>(configuration)
	return {
		Name = template.Name,

		Bind = function(_)
			return Entity.Bind(template)
		end,

		WithServer = function<TServer>(_, methods: TServer)
			return Entity.Bind(template:WithServer(methods))
		end,

		WithClient = function<TClient>(_, methods: TClient)
			return Entity.Bind(template:WithClient(methods))
		end,
	}
end

return Sylith
