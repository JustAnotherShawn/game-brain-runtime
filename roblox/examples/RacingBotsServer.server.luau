-- Server Script (ServerScriptService): runs the racing sample for each player who joins, and for a stand-in
-- player id 0 when the server starts empty. Decisions are made here, on the server only.
local Players = game:GetService("Players")
local ServerStorage = game:GetService("ServerStorage")

local Sample = require(ServerStorage:WaitForChild("JacGameBrainExamples"):WaitForChild("RacingBotsSample"))

local TICK_SECONDS = 0.25 -- real seconds per game tick (the race is 36 ticks)

local function raceFor(userId: number, seed: number)
	local ok, err = pcall(Sample.run, { races = 3, seed = seed, userId = userId, tickSeconds = TICK_SECONDS, quiet = true })
	if not ok then
		warn("RACE FAILED: " .. tostring(err))
	end
end

-- Start a player's races once their device has loaded the game (and any pre-roll ad has ended).
local function whenConnected(player: Player)
	while player.Parent ~= nil and player.Presence ~= Enum.PlayerPresence.Connected do
		player:GetPropertyChangedSignal("Presence"):Wait()
	end
	if player.Parent ~= nil then
		raceFor(player.UserId, 200)
	end
end

Players.PlayerAdded:Connect(whenConnected)

task.defer(raceFor, 0, 100)
