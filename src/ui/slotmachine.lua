-- Slot machine UI component

local slotMachine = {}

-- Constants
local SYMBOLS     = { "7", "BAR", "BELL", "CHERRY", "STAR" }
local REEL_COUNT  = 3
local VISIBLE     = 3        -- symbols visible per reel (top, center, bottom)
local SYMBOL_H    = 70       -- height of one symbol cell
local REEL_W      = 160
local REEL_PAD    = 20       -- horizontal gap between reels
local SPIN_SPEED  = 800      -- pixels per second when spinning
local STOP_DELAY  = 0.35     -- seconds between each reel stopping

-- Layout (computed in load)
local totalW, totalH
local originX, originY

-- Reel state
local reels = {}
-- Each reel: { symbols=[], offset=0, spinning=bool, stopTimer=0, targetReel=n }

local state = "idle"   -- "idle" | "spinning" | "stopping"
local stopQueue = 0    -- how many reels still need to stop
local stopTimer = 0

local font
local smallFont

-- Build a randomised strip of symbols for a reel (long enough to scroll)
local function makeStrip(len)
    local strip = {}
    for i = 1, len do
        strip[i] = SYMBOLS[love.math.random(#SYMBOLS)]
    end
    return strip
end

function slotMachine.load()
    font      = love.graphics.newFont(36)
    smallFont = love.graphics.newFont(14)

    totalW = REEL_COUNT * REEL_W + (REEL_COUNT - 1) * REEL_PAD
    totalH = VISIBLE * SYMBOL_H
    originX = (1280 - totalW) / 2
    originY = (720  - totalH) / 2

    for i = 1, REEL_COUNT do
        reels[i] = {
            strip    = makeStrip(40),
            offset   = 0,
            spinning = false,
            speed    = 0,
        }
    end
end

-- Returns the symbol string at a given pixel offset within a reel strip
local function getSymbol(reel, row)
    local stripLen = #reel.strip
    local cellIndex = math.floor(reel.offset / SYMBOL_H) + row
    -- wrap into strip bounds
    cellIndex = ((cellIndex - 1) % stripLen) + 1
    return reel.strip[cellIndex]
end

-- Center symbol (row 2 of 3) — used for result display
local function centerSymbol(reel)
    return getSymbol(reel, 2)
end

local function startSpin()
    state     = "spinning"
    stopQueue = REEL_COUNT
    stopTimer = 0
    for i = 1, REEL_COUNT do
        reels[i].spinning = true
        reels[i].speed    = SPIN_SPEED
        -- Extend strip so it never runs out while spinning
        reels[i].strip = makeStrip(80)
        reels[i].offset = 0
    end
end

local function stopNextReel()
    for i = 1, REEL_COUNT do
        if reels[i].spinning then
            reels[i].spinning = false
            reels[i].speed    = 0
            -- Snap offset to nearest symbol boundary
            reels[i].offset = math.floor(reels[i].offset / SYMBOL_H) * SYMBOL_H
            stopQueue = stopQueue - 1
            if stopQueue == 0 then
                state = "idle"
            end
            return
        end
    end
end

function slotMachine.update(dt)
    if state == "stopping" then
        stopTimer = stopTimer - dt
        if stopTimer <= 0 then
            stopNextReel()
            if state == "stopping" and stopQueue > 0 then
                stopTimer = STOP_DELAY
            end
        end
    end

    for i = 1, REEL_COUNT do
        local r = reels[i]
        if r.spinning then
            r.offset = r.offset + r.speed * dt
            -- Wrap offset within strip length
            local maxOffset = #r.strip * SYMBOL_H
            if r.offset >= maxOffset then
                r.offset = r.offset % maxOffset
            end
        end
    end
end

function slotMachine.draw()
    local W, H = 1280, 720

    -- Background
    love.graphics.setColor(0.08, 0.08, 0.12)
    love.graphics.rectangle("fill", 0, 0, W, H)

    -- Title
    love.graphics.setFont(font)
    love.graphics.setColor(1, 0.85, 0.2)
    love.graphics.printf("SLOT ROGUELITE", 0, 40, W, "center")

    -- Outer frame
    local framepad = 24
    love.graphics.setColor(0.6, 0.5, 0.2)
    love.graphics.setLineWidth(4)
    love.graphics.rectangle("line",
        originX - framepad,
        originY - framepad,
        totalW  + framepad * 2,
        totalH  + framepad * 2,
        8, 8)

    -- Inner frame fill
    love.graphics.setColor(0.05, 0.05, 0.08)
    love.graphics.rectangle("fill",
        originX - framepad + 2,
        originY - framepad + 2,
        totalW  + framepad * 2 - 4,
        totalH  + framepad * 2 - 4,
        8, 8)

    -- Reels
    love.graphics.setScissor(originX, originY, totalW, totalH)
    for i = 1, REEL_COUNT do
        local r     = reels[i]
        local rx    = originX + (i - 1) * (REEL_W + REEL_PAD)
        local subOff = r.offset % SYMBOL_H  -- fractional pixel scroll

        -- Draw VISIBLE+1 rows to cover the partial scroll
        for row = 0, VISIBLE do
            local sym = getSymbol(r, row + 1)
            local sy  = originY + row * SYMBOL_H - subOff

            -- Cell background
            love.graphics.setColor(0.12, 0.12, 0.18)
            love.graphics.rectangle("fill", rx, sy, REEL_W, SYMBOL_H - 2)

            -- Symbol text
            if r.spinning then
                love.graphics.setColor(0.7, 0.7, 0.7)
            else
                love.graphics.setColor(1, 1, 1)
            end
            love.graphics.setFont(font)
            love.graphics.printf(sym, rx, sy + (SYMBOL_H - font:getHeight()) / 2, REEL_W, "center")
        end

        -- Reel divider lines
        love.graphics.setColor(0.3, 0.25, 0.1)
        love.graphics.setLineWidth(2)
        if i < REEL_COUNT then
            love.graphics.line(
                rx + REEL_W + REEL_PAD / 2,
                originY,
                rx + REEL_W + REEL_PAD / 2,
                originY + totalH)
        end
    end
    love.graphics.setScissor()

    -- Centre-row highlight (payline)
    local lineY = originY + SYMBOL_H + SYMBOL_H / 2
    love.graphics.setColor(1, 0.85, 0.2, 0.25)
    love.graphics.rectangle("fill", originX, lineY - SYMBOL_H / 2, totalW, SYMBOL_H)
    love.graphics.setColor(1, 0.85, 0.2, 0.7)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle("line", originX, lineY - SYMBOL_H / 2, totalW, SYMBOL_H)

    -- Result / status text
    love.graphics.setFont(smallFont)
    if state == "idle" then
        -- Check win
        local s1, s2, s3 = centerSymbol(reels[1]), centerSymbol(reels[2]), centerSymbol(reels[3])
        if s1 == s2 and s2 == s3 then
            love.graphics.setColor(1, 0.85, 0.2)
            love.graphics.printf("*** " .. s1 .. "  " .. s2 .. "  " .. s3 .. " — WINNER! ***", 0, originY + totalH + 40, W, "center")
        else
            love.graphics.setColor(0.6, 0.6, 0.6)
            love.graphics.printf("Press SPACE to spin", 0, originY + totalH + 40, W, "center")
        end
    elseif state == "spinning" or state == "stopping" then
        love.graphics.setColor(0.8, 0.8, 0.8)
        love.graphics.printf("Spinning...", 0, originY + totalH + 40, W, "center")
    end
end

function slotMachine.keypressed(key)
    if key == "space" then
        if state == "idle" then
            startSpin()
            -- Begin stopping reels after initial delay
            state     = "stopping"
            stopTimer = STOP_DELAY * 2   -- let it spin a moment before stopping
        end
    end
end

return slotMachine
