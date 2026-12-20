--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const framework = ReplicatedStorage.Packages.Sylith
const Router = require(framework.NetworkRouter)
const Scythe = require(ReplicatedStorage.Packages.Scythe)

type Message = { Id: number, Slot: number, Sequence: number, Data: unknown }
type Port = { Listen: ((unknown, Player) -> ()) -> () -> () }

const function testInvalidContract()
	const Network = require(framework.Network)
	const ByteNet = require(ReplicatedStorage.Packages.ByteNetMax)
	const name = "InvalidContractTest"
	const function define(interval: number, validate: ((unknown) -> boolean)?)
		Network.Define(name, function()
			return {
				Cast = { Kind = "Request" :: "Request", Data = ByteNet.uint8, Interval = interval, Validate = validate },
			}
		end)
	end
	const accepted, missing = pcall(define, 1, nil)
	assert(not accepted and string.find(tostring(missing), "validator"), "Missing validator accepted")
	const retried, invalid = pcall(define, 0, function()
		return true
	end)
	assert(not retried and string.find(tostring(invalid), "interval"), "Failed definition reserved its name")
end

return function()
	testInvalidContract()
	const player = assert(game:GetService("Players"):GetPlayers()[1], "Play with a client")
	local receive: (Message, Player?) -> () = function()
		error("No listener")
	end
	local registrations = 0
	const packet: Router.Packet = {
		send = function()
			error("Unexpected send")
		end,
		sendTo = function()
			error("Unexpected sendTo")
		end,
		listen = function(callback)
			registrations += 1
			receive = callback
			return function() end
		end,
	}
	const rule: Router.Rule = {
		Request = true,
		Interval = 0,
		Validate = function(value)
			return value == 123
		end,
	}
	Router.Register(packet, rule)
	const scope = Scythe.scope()
	local owner: Player? = nil
	local visible = true
	local hits = 0
	const function add(replicaId: number, slot: number, amount: number)
		const view = Router.Open({ Request = packet }, { Request = rule }, scope)
		Router.Attach(view, {
			Id = replicaId,
			Slot = slot,
			Visible = function()
				return visible
			end,
			Owner = function()
				return owner
			end,
		})
		const port = view.Packets.Request :: Port
		const stop = port.Listen(function(value, sender)
			assert(sender == player and value == 123, "Invalid dispatch")
			hits += amount
		end)
		return view, stop
	end

	const first, stop = add(10, 1, 1)
	add(10, 2, 10)
	add(20, 1, 100)
	assert(registrations == 1, "Listener was registered per component")
	const function request(replicaId: number, slot: number, sequence: number, data: number)
		receive({ Id = replicaId, Slot = slot, Sequence = sequence, Data = data }, player)
	end
	request(10, 1, 1, 123)
	assert(hits == 0, "Ownerless input accepted")
	owner = player
	visible = false
	request(10, 1, 1, 123)
	visible = true
	request(10, 1, 1, 0)
	request(10, 99, 2, 123)
	assert(hits == 0, "Unauthorized, invalid or unknown input accepted")
	request(10, 1, 2, 123)
	request(10, 1, 2, 123)
	request(10, 1, 1, 123)
	assert(hits == 1, "Duplicate or stale sequence accepted")
	const valid = rule.Validate
	rule.Validate = function()
		owner = nil
		return true
	end
	request(10, 1, 3, 123)
	assert(hits == 1, "Request survived an owner change during validation")
	owner = player
	rule.Validate = valid
	rule.Interval = 60
	request(10, 2, 1, 123)
	request(10, 2, 2, 123)
	request(20, 1, 1, 123)
	assert(hits == 111, "Cross-talk or incorrect rate limit")
	stop()
	request(10, 1, 4, 123)
	Router.Detach(first)
	add(10, 3, 1000)
	request(10, 1, 4, 123)
	assert(hits == 111, "Detached listener or stale address survived")
	Scythe.destroy(scope)
	request(10, 3, 1, 123)
	assert(hits == 111, "Destroyed scope received a packet")
end
