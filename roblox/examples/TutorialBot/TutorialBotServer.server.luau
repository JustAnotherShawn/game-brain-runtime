--!nonstrict
-- The tutorial race on screen (docs/tutorials/roblox.md). A Script in ServerScriptService: when the server starts
-- it builds a small track in the Workspace, races the bot against the rival one tick per TICK_SECONDS, and shows the
-- bot's plan, why it last held its plan and every receipt on a sign. The brain runs on the server only; players see
-- only the parts and the sign text the server sets.

local ServerStorage = game:GetService("ServerStorage")

local TutorialBot = require(ServerStorage:WaitForChild("TutorialBot"))

-- Change these and press Play again.
local PERSONALITY = "aggressor" -- aggressor, strategist, survivor, gambler, rival or general
local DIFFICULTY = "normal" -- easy, normal or hard
local SEED = 1
local TICK_SECONDS = 1

local TRACK_LENGTH = 80 -- studs
local START = Vector3.new(-40, 1, -30)

local function part(name: string, size: Vector3, position: Vector3, color: Color3, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.Size = size
	p.Position = position
	p.Color = color
	p.Parent = parent
	return p
end

local folder = Instance.new("Folder")
folder.Name = "TutorialRace"
folder.Parent = workspace
local track = part("Track", Vector3.new(TRACK_LENGTH + 8, 0.2, 10), START + Vector3.new(TRACK_LENGTH / 2, -0.4, 0),
	Color3.fromRGB(40, 40, 46), folder)
part("Finish", Vector3.new(0.5, 0.3, 10), START + Vector3.new(TRACK_LENGTH, -0.3, 0), Color3.new(1, 1, 1), folder)
local botCar = part("Bot", Vector3.new(4, 2, 2.5), START + Vector3.new(0, 0, -2.5), Color3.fromRGB(230, 80, 50), folder)
local rivalCar = part("Rival", Vector3.new(4, 2, 2.5), START + Vector3.new(0, 0, 2.5), Color3.fromRGB(50, 120, 230), folder)

-- The sign faces the spawn point, behind the track.
local sign = part("Sign", Vector3.new(64, 22, 0.5), Vector3.new(0, 12, -42), Color3.fromRGB(20, 20, 24), folder)
sign.CFrame = CFrame.new(sign.Position) * CFrame.Angles(0, math.pi, 0)
local gui = Instance.new("SurfaceGui")
gui.Face = Enum.NormalId.Front
gui.PixelsPerStud = 20
gui.Parent = sign
local text = Instance.new("TextLabel")
text.Size = UDim2.fromScale(1, 1)
text.BackgroundTransparency = 1
text.TextColor3 = Color3.new(1, 1, 1)
text.TextXAlignment = Enum.TextXAlignment.Left
text.TextYAlignment = Enum.TextYAlignment.Top
text.TextSize = 30
text.Font = Enum.Font.SourceSans
text.Parent = gui

local function show(r)
	local race = r.race
	botCar.Position = START + Vector3.new(math.clamp(race.bot.progress, 0, 1) * TRACK_LENGTH, 0, -2.5)
	rivalCar.Position = START + Vector3.new(math.clamp(race.rival.progress, 0, 1) * TRACK_LENGTH, 0, 2.5)
	track.Color = if race:wet() > 0 then Color3.fromRGB(40, 60, 110) else Color3.fromRGB(40, 40, 46)
	local check = r.brain.lastCheck
	local lines = {
		string.format("  Tick %d%s   %s, %s, seed %d", race.t, if race:wet() > 0 then "   RAIN" else "", PERSONALITY,
			DIFFICULTY, race.seed),
		string.format("  Bot plays %s%s", if r.brain.current then r.brain:label(r.brain.current) else "...",
			if check and check.why then "   (last check: " .. check.why .. ")" else ""),
		"",
	}
	for i = math.max(1, #r.lines - 7), #r.lines do
		table.insert(lines, "  " .. r.lines[i])
	end
	text.Text = table.concat(lines, "\n")
end

-- Each finished race is added to ServerStorage.JacGameBrainOutput.TutorialLog (one match log line per race).
local function keepLogLine(line: string)
	local out = ServerStorage:FindFirstChild("JacGameBrainOutput")
	if out == nil then
		out = Instance.new("Folder")
		out.Name = "JacGameBrainOutput"
		out.Parent = ServerStorage
	end
	local value = out:FindFirstChild("TutorialLog")
	if value == nil then
		value = Instance.new("StringValue")
		value.Name = "TutorialLog"
		value.Parent = out
	end
	if #value.Value + #line < 190000 then -- keep the StringValue comfortably small
		value.Value ..= line .. "\n"
	end
end

local model = TutorialBot.loadModel()
local seed = SEED
while true do
	local r = TutorialBot.newRace({ model = model, personality = PERSONALITY, difficulty = DIFFICULTY, seed = seed })
	show(r)
	while not r.race.over do
		task.wait(TICK_SECONDS)
		r.tick()
		show(r)
	end
	keepLogLine(r.logLine)
	task.wait(8) -- then race again with the next seed
	seed += 1
end
