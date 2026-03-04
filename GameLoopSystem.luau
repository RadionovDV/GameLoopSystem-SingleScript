local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RoomsFolder = Workspace:FindFirstChild("Rooms")
local Lobby = Workspace:FindFirstChild("Lobby")
local Rooms

local CONFIG = {
	LobbySeconds = 2, -- time players stay in lobby before round starts
	RoundSeconds = 5, -- maximum time allowed to finish the race
	IntermissionSeconds = 2, -- delay between rounds
	TeleportPadOffset = Vector3.new(0, 4, 0), -- prevents spawning inside the floor
	MinimumPlayersToStart = 1, -- minimum number of players needed to start round
}

local function readRooms(): { Model }
	local rooms: { Model } = {}

	for _, child in RoomsFolder:GetChildren() do
		if child:IsA("Model") then
			table.insert(rooms, child)
		end
	end

	table.sort(rooms, function(a, b)
		return a.Name < b.Name
	end)

	return rooms
end

-- Reads all room models inside the Rooms folder
Rooms = readRooms()

local function findBasePart(root, name)
	local inst = root:FindFirstChild(name, true)

	if inst and inst:IsA("BasePart") then
		return inst
	end

	return nil
end

local function getHumanoidFromPart(part)
	local model = part:FindFirstAncestorOfClass("Model")

	if not model then
		return nil
	end

	local hum = model:FindFirstChildOfClass("Humanoid")
	return hum
end

local function getPlayerFromTouchedPart(part)
	local model = part:FindFirstAncestorOfClass("Model")

	if not model then
		return nil
	end

	return Players:GetPlayerFromCharacter(model)
end

-- Adds wins to a player using Attributes
local function setPlayerWins(plr, delta)
	local current = plr:GetAttribute("Wins")

	if typeof(current) ~= "number" then
		current = 0
	end

	plr:SetAttribute("Wins", current + delta)
end

local function pickRoomIndex(lastIndex)
	if not lastIndex then
		return 1
	end

	local currentIndex = lastIndex % 3 + 1
	return currentIndex
end

-- Teleports a player to the selected room
-- Uses Spawn part if available, otherwise StartLine
local function teleportPlayerToRoom(plr, room)
	local char = plr.Character
	if not char then
		return
	end

	local hrp = char:FindFirstChild("HumanoidRootPart")

	if not hrp then
		return
	end

	local spawnPart = findBasePart(room, "Spawn") or findBasePart(room, "StartLine")

	if not spawnPart then
		return
	end

	-- Reset physics so player doesn't carry previous velocity
	local targetCFrame = spawnPart.CFrame + CONFIG.TeleportPadOffset
	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.AssemblyAngularVelocity = Vector3.zero
	hrp.CFrame = targetCFrame
end

local function teleportAllPlayers(room)
	for _, plr in Players:GetPlayers() do
		teleportPlayerToRoom(plr, room)
	end
end

local function countPlayers()
	return #Players:GetPlayers()
end

-- Used when cleaning up finish line detectors
local function disconnectAll(conns)
	for i = #conns, 1, -1 do
		conns[i]:Disconnect()
		conns[i] = nil
	end
end

-- When a player touches the finish line they win the round
local function attachFinishDetector(room, onWinner)
	local finish = findBasePart(room, "FinishLine")

	if not finish then
		return {}
	end

	local connections = {}
	local locked = false -- prevents multiple winners

	local function acceptTouch(other)
		if locked then
			return
		end

		local plr = getPlayerFromTouchedPart(other)

		if not plr then
			return
		end

		locked = true
		onWinner(plr)
	end

	table.insert(connections, finish.Touched:Connect(acceptTouch))

	return connections
end

-- Game loop class. Controls round state and transitions
local Loop = {}
Loop.__index = Loop

function Loop.new()
	local self = setmetatable({}, Loop)

	self.State = "Lobby"
	self.StateEndsAt = 0.0
	self.RoundEndsAt = 0.0
	self.RoundNumber = 0
	self.ActiveRoomIndex = 0
	self.ActiveConnections = {}
	self.WinnerUserId = 0
	self.HeartbeatConn = nil

	return self
end

-- Changes the current game state
function Loop:setState(state, duration)
	self.State = state
	self.StateEndsAt = os.clock() + duration
end

-- Lobby state: waiting for the next round
function Loop:beginLobby()
	self.WinnerUserId = 0
	self:setState("Lobby", CONFIG.LobbySeconds)
end

-- Intermission state: short break after a round
function Loop:beginIntermission()
	disconnectAll(self.ActiveConnections)
	self.ActiveConnections = {}

	self:setState("Intermission", CONFIG.IntermissionSeconds)

	-- Send players back to lobby
	teleportAllPlayers(Lobby)
end

-- Starts a new round
function Loop:beginRound()
	if countPlayers() < CONFIG.MinimumPlayersToStart then
		self:beginLobby()
		return
	end

	self.RoundNumber += 1

	self.ActiveRoomIndex = pickRoomIndex(self.ActiveRoomIndex)
	local room = Rooms[self.ActiveRoomIndex]

	self.WinnerUserId = 0
	self.RoundEndsAt = os.clock() + CONFIG.RoundSeconds

	self:setState("Playing", CONFIG.RoundSeconds)

	teleportAllPlayers(room)

	-- Detect winner
	self.ActiveConnections = attachFinishDetector(room, function(winner: Player)

		if self.State ~= "Playing" then
			return
		end

		self.WinnerUserId = winner.UserId
		setPlayerWins(winner, 1)

		self:beginIntermission()
	end)
end

-- Updates the round timer
function Loop:updateTimer()
	local now = os.clock()
	local remaining = 0.0

	if self.State == "Playing" then
		remaining = math.max(0, self.RoundEndsAt - now)
	else
		remaining = math.max(0, self.StateEndsAt - now)
	end
end

-- Main loop step
function Loop:step()
	local now = os.clock()

	self:updateTimer()

	if self.State == "Lobby" then
		if now >= self.StateEndsAt then
			self:beginRound()
		end

	elseif self.State == "Playing" then
		if now >= self.RoundEndsAt then
			self:beginIntermission()
		end

	elseif self.State == "Intermission" then
		if now >= self.StateEndsAt then
			print("step 1")
			self:beginLobby()
		end
	end
end

-- Starts the system
function Loop:start()

	self:beginLobby()

	-- Run game loop every frame
	self.HeartbeatConn = RunService.Heartbeat:Connect(function()
		self:step()
	end)

	Players.PlayerAdded:Connect(function(plr)

		if typeof(plr:GetAttribute("Wins")) ~= "number" then
			plr:SetAttribute("Wins", 0)
		end

		plr.CharacterAdded:Connect(function()

			if self.State == "Playing" then
				local room = Rooms[self.ActiveRoomIndex]

				if room then
					teleportPlayerToRoom(plr, room)
				end
			end
		end)
	end)

	for _, plr in Players:GetPlayers() do
		if typeof(plr:GetAttribute("Wins")) ~= "number" then
			plr:SetAttribute("Wins", 0)
		end
	end
end

local loop = Loop.new()
loop:start()