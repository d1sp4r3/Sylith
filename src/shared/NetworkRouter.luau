--!strict

const Players = game:GetService("Players")
const Scythe = require(script.Parent.Parent.Scythe)
const isServer = game:GetService("RunService"):IsServer()

-- Replica IDs are unique across worlds. A component slot is monotonic within
-- its Replica, including when a component with the same key is recreated.
export type Address = {
	Id: number,
	Slot: number,
	Visible: ((Player) -> boolean)?,
	Owner: (() -> Player?)?,
}

type Message = { Id: number, Slot: number, Sequence: number, Data: unknown }
export type Packet = {
	send: (Message) -> (),
	sendTo: (Message, Player) -> (),
	listen: ((Message, Player?) -> ()) -> () -> (),
}
export type Rule = {
	Request: boolean,
	Interval: number,
	Validate: ((unknown) -> boolean)?,
}
type Listener = (unknown, Player?) -> ()
type History = { sequence: number, nextTime: number }
type Channel = {
	address: Address?,
	sequence: number,
	history: { [Player]: History },
	listeners: { [Listener]: boolean },
}
type Binding = {
	channels: { [Packet]: Channel },
}

const Router = {}
const bindings: { [unknown]: Binding } = {}
const routes: { [Packet]: { [number]: { [number]: Channel } } } = {}

function Router.Register(packet: Packet, rule: Rule)
	assert(not routes[packet], "Duplicate ECF packet")
	if rule.Request then
		assert(typeof(rule.Validate) == "function", "Requests require a validator")
	end
	const index: { [number]: { [number]: Channel } } = {}
	routes[packet] = index
	if rule.Request ~= isServer then
		return
	end

	packet.listen(function(message, player)
		const slots = index[message.Id]
		const channel = slots and slots[message.Slot]
		const address = channel and channel.address
		if not channel or not address then
			return
		end
		if isServer then
			if not player or not address.Visible or not address.Visible(player) then
				return
			end
			if address.Id ~= 0 and (not address.Owner or address.Owner() ~= player) then
				return
			end
			const now = os.clock()
			const previous = channel.history[player]
			if message.Sequence == 0 or (previous and message.Sequence <= previous.sequence) then
				return
			end
			const nextTime = if previous then previous.nextTime else 0
			-- Consume each sequence even when rate limited.
			channel.history[player] = { sequence = message.Sequence, nextTime = nextTime }
			if now < nextTime then
				return
			end
			channel.history[player].nextTime = now + rule.Interval
			const validate = rule.Validate
			if not validate then
				return
			end
			const succeeded, accepted = pcall(validate, message.Data)
			if not succeeded then
				warn(`[Sylith] Request validator failed: {accepted}`)
				return
			end
			-- A validator can yield while the entity changes owners or detaches.
			if
				accepted ~= true
				or channel.address ~= address
				or not address.Visible(player)
				or (address.Id ~= 0 and (not address.Owner or address.Owner() ~= player))
			then
				return
			end
		end
		for listener in table.clone(channel.listeners) do
			if channel.listeners[listener] and channel.address == address then
				task.spawn(listener, message.Data, player)
			end
		end
	end)
end

function Router.Detach(view: unknown)
	const binding = bindings[view]
	if not binding then
		return
	end
	for packet, channel in binding.channels do
		const address = channel.address
		if address then
			const index = routes[packet]
			const slots = index[address.Id]
			slots[address.Slot] = nil
			if not next(slots) then
				index[address.Id] = nil
			end
			channel.address = nil
			channel.sequence = 0
			table.clear(channel.history)
		end
	end
end

function Router.Attach(view: unknown, address: Address)
	const binding = assert(bindings[view], "Invalid or destroyed network")
	for packet, channel in binding.channels do
		const slots = routes[packet][address.Id]
		assert(not channel.address and not (slots and slots[address.Slot]), "Network address already bound")
	end
	for packet, channel in binding.channels do
		const index = routes[packet]
		const slots = index[address.Id] or {}
		index[address.Id] = slots
		slots[address.Slot] = channel
		channel.address = address
	end
end

const function sender(channel: Channel, packet: Packet)
	return function(data: unknown, target: Player?): boolean
		const address = channel.address
		if not address then
			return false
		end
		channel.sequence += 1
		const message = { Id = address.Id, Slot = address.Slot, Sequence = channel.sequence, Data = data }
		if not isServer then
			packet.send(message)
			return true
		end
		const visible = assert(address.Visible, "Missing server audience")
		if target then
			if not visible(target) then
				return false
			end
			packet.sendTo(message, target)
			return true
		end
		local sent = false
		for _, player in Players:GetPlayers() do
			if visible(player) then
				packet.sendTo(message, player)
				sent = true
			end
		end
		return sent
	end
end

function Router.Open(packets: { [string]: Packet }, rules: { [string]: Rule }, scope: Scythe.Scope)
	assert(Scythe.isAlive(scope), "Network requires a live scope")
	const ports: { [string]: unknown } = {}
	const view = table.freeze({ Packets = ports })
	const channels: { [Packet]: Channel } = {}
	for name, packet in packets do
		const channel: Channel = {
			address = nil,
			listeners = {},
			history = setmetatable({}, { __mode = "k" }),
			sequence = 0,
		}
		channels[packet] = channel
		if rules[name].Request == isServer then
			ports[name] = table.freeze({
				Listen = function(callback: Listener)
					assert(Scythe.isAlive(scope), "Network has been destroyed")
					assert(not channel.listeners[callback], "Listener already registered")
					channel.listeners[callback] = true
					local connected = true
					return function()
						if connected then
							connected = false
							channel.listeners[callback] = nil
						end
					end
				end,
			})
		else
			ports[name] = table.freeze({ Send = sender(channel, packet) })
		end
	end
	table.freeze(ports)
	bindings[view] = { channels = channels }
	Scythe.add(scope, function()
		Router.Detach(view)
		bindings[view] = nil
		for _, channel in channels do
			table.clear(channel.listeners)
		end
	end)
	return view
end

return Router
