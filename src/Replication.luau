--!strict

const Replication = { Token = "ECFEntity", WorldToken = "ECFWorld" }

export type Record = {
	Name: string,
	Key: string,
	Props: unknown,
	State: unknown,
	Dependencies: { [string]: string }?,
}

export type Data = {
	Components: { [string]: Record },
	InstanceId: string?,
}

-- Replica retains input tables, so validate and isolate outgoing data.
const function copy(value: unknown, stack: { [unknown]: boolean }): unknown
	if typeof(value) ~= "table" then
		const kind = typeof(value)
		assert(
			value == nil
				or kind == "string"
				or kind == "number"
				or kind == "boolean"
				or kind == "Vector3"
				or kind == "Vector2"
				or kind == "Color3"
				or kind == "CFrame",
			`Unsupported replicated value: {kind}`
		)
		return value
	end
	assert(not stack[value] and getmetatable(value) == nil, "Replicated data must be plain, acyclic tables")
	stack[value] = true
	const result: { [unknown]: unknown } = {}
	local numbers, strings, last = 0, 0, 0
	for key, child in value :: { [unknown]: unknown } do
		if typeof(key) == "number" then
			assert(key > 0 and key % 1 == 0, "Invalid replicated array index")
			numbers += 1
			last = math.max(last, key)
		else
			assert(typeof(key) == "string", "Replicated dictionary keys must be strings")
			strings += 1
		end
		result[key] = copy(child, stack)
	end
	assert(numbers == last and (numbers == 0 or strings == 0), "Sparse or mixed replicated table")
	stack[value] = nil
	return result
end

function Replication.Copy(value: unknown): unknown
	return copy(value, {})
end

return Replication
