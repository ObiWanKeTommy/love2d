-- Slot machine UI component

local slotMachine = {}

-- Constants
local SYMBOLS         = { "7", "BAR", "BELL", "CHERRY", "STAR" }
local REEL_COUNT      = 3
local VISIBLE         = 3        -- symbols visible per reel
local SYMBOL_H        = 70
local REEL_W          = 160
local REEL_PAD        = 20
local SPIN_SPEED      = 800      -- px/s at full speed
local STOP_DELAY      = 0.35     -- seconds between each reel starting to brake
local SPIN_COST       = 10
local PAYOUTS         = { ["7"] = 100, STAR = 75, BELL = 50, BAR = 30, CHERRY = 20 }
local BRAKE_DURATION  = 0.55     -- seconds for ease-out deceleration
local BOUNCE_DURATION = 0.45     -- seconds for landing bounce
local BOUNCE_AMP      = 9        -- px overshoot
local COIN_SCALE_DUR  = 0.4      -- seconds for coin counter pop

-- Layout (computed in load)
local totalW, totalH
local originX, originY

-- Reel state
-- Each reel: strip, offset, spinning, braking, brakeTimer, brakeStart,
--            brakeTarget, bounceT, bounceOff
local reels = {}

local state     = "idle"  -- "idle" | "spinning" | "stopping"
local stopQueue = 0
local stopTimer = 0

local coins          = 100
local lastWin        = 0
local winPulse       = 0    -- increments while a win is displayed

local shakeTimer     = 0
local shakeX         = 0
local shakeY         = 0
local coinScaleTimer = 0

local font
local smallFont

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

    totalW  = REEL_COUNT * REEL_W + (REEL_COUNT - 1) * REEL_PAD
    totalH  = VISIBLE * SYMBOL_H
    originX = (1280 - totalW) / 2
    originY = (720  - totalH) / 2

    for i = 1, REEL_COUNT do
        reels[i] = {
            strip       = makeStrip(40),
            offset      = 0,
            spinning    = false,
            braking     = false,
            brakeTimer  = 0,
            brakeStart  = 0,
            brakeTarget = 0,
            bounceT     = -1,
            bounceOff   = 0,
        }
    end
end

local function getSymbol(reel, row)
    local stripLen  = #reel.strip
    local cellIndex = math.floor(reel.offset / SYMBOL_H) + row
    cellIndex = ((cellIndex - 1) % stripLen) + 1
    return reel.strip[cellIndex]
end

local function centerSymbol(reel)
    return getSymbol(reel, 2)
end

-- Draw a symbol centred at (cx, cy).
-- dimmed: reel is at full spin speed (symbols blurred)
local function drawSymbol(sym, cx, cy, dimmed)
    local a = dimmed and 0.45 or 1.0

    if sym == "CHERRY" then
        love.graphics.setColor(0.9, 0.1, 0.1, a)
        love.graphics.circle("fill", cx - 11, cy + 10, 11)
        love.graphics.circle("fill", cx + 11, cy + 10, 11)
        love.graphics.setColor(0.5, 0, 0, a)
        love.graphics.setLineWidth(1.5)
        love.graphics.circle("line", cx - 11, cy + 10, 11)
        love.graphics.circle("line", cx + 11, cy + 10, 11)
        love.graphics.setColor(0.15, 0.7, 0.15, a)
        love.graphics.setLineWidth(2.5)
        love.graphics.line(cx - 11, cy - 1,  cx,  cy - 14)
        love.graphics.line(cx + 11, cy - 1,  cx,  cy - 14)
        love.graphics.line(cx,      cy - 14, cx,  cy - 22)

    elseif sym == "BELL" then
        love.graphics.setColor(1, 0.85, 0.1, a)
        love.graphics.polygon("fill",
            cx,      cy - 24,
            cx + 6,  cy - 19,
            cx + 20, cy - 4,
            cx + 22, cy + 9,
            cx - 22, cy + 9,
            cx - 20, cy - 4,
            cx - 6,  cy - 19)
        love.graphics.rectangle("fill", cx - 23, cy + 9, 46, 7, 2, 2)
        love.graphics.setColor(0.75, 0.55, 0, a)
        love.graphics.circle("fill", cx, cy + 18, 5)
        love.graphics.setColor(0.7, 0.5, 0, a)
        love.graphics.setLineWidth(2)
        love.graphics.polygon("line",
            cx,      cy - 24,
            cx + 6,  cy - 19,
            cx + 20, cy - 4,
            cx + 22, cy + 9,
            cx - 22, cy + 9,
            cx - 20, cy - 4,
            cx - 6,  cy - 19)

    elseif sym == "7" then
        love.graphics.setColor(0.95, 0.1, 0.1, a)
        love.graphics.setLineWidth(9)
        love.graphics.line(cx - 18, cy - 22, cx + 18, cy - 22)
        love.graphics.line(cx + 18, cy - 22, cx + 2,  cy + 24)
        love.graphics.setLineWidth(6)
        love.graphics.line(cx - 2,  cy + 1,  cx + 13, cy + 1)

    elseif sym == "BAR" then
        love.graphics.setColor(0.65, 0.65, 0.72, a)
        love.graphics.rectangle("fill", cx - 27, cy - 13, 54, 26, 4, 4)
        love.graphics.setColor(0.88, 0.88, 0.94, a)
        love.graphics.rectangle("fill", cx - 25, cy - 11, 50, 10, 3, 3)
        love.graphics.setColor(0.35, 0.35, 0.42, a)
        love.graphics.setLineWidth(2)
        love.graphics.rectangle("line", cx - 27, cy - 13, 54, 26, 4, 4)
        love.graphics.setColor(0.1, 0.1, 0.15, a)
        love.graphics.setFont(smallFont)
        love.graphics.printf("BAR", cx - 27, cy - 6, 54, "center")

    elseif sym == "STAR" then
        love.graphics.setColor(1, 0.85, 0.1, a)
        local Ro, Ri = 25, 10
        local verts = {}
        for k = 0, 4 do
            local ao = math.rad(-90 + k * 72)
            local ai = math.rad(-90 + k * 72 + 36)
            table.insert(verts, cx + Ro * math.cos(ao))
            table.insert(verts, cy + Ro * math.sin(ao))
            table.insert(verts, cx + Ri * math.cos(ai))
            table.insert(verts, cy + Ri * math.sin(ai))
        end
        love.graphics.polygon("fill", verts)
        love.graphics.setColor(0.75, 0.6, 0, a)
        love.graphics.setLineWidth(2)
        love.graphics.polygon("line", verts)
    end
end

local function startSpin()
    coins          = coins - SPIN_COST
    coinScaleTimer = COIN_SCALE_DUR
    lastWin        = 0
    winPulse       = 0
    state          = "spinning"
    stopQueue      = REEL_COUNT
    stopTimer      = 0
    for i = 1, REEL_COUNT do
        local r     = reels[i]
        r.spinning  = true
        r.braking   = false
        r.brakeTimer = 0
        r.bounceT   = -1
        r.bounceOff = 0
        r.strip     = makeStrip(80)
        r.offset    = 0
    end
end

-- Begin ease-out deceleration for the next still-spinning reel.
-- stopQueue is NOT decremented here; that happens when braking finishes.
local function startBrakingNextReel()
    for i = 1, REEL_COUNT do
        local r = reels[i]
        if r.spinning then
            r.spinning    = false
            r.braking     = true
            r.brakeTimer  = 0
            r.brakeStart  = r.offset
            -- Land on a clean symbol boundary a few cells ahead
            r.brakeTarget = math.ceil((r.offset + SYMBOL_H * 2.5) / SYMBOL_H) * SYMBOL_H
            return
        end
    end
end

function slotMachine.update(dt)
    -- Sequence: fire braking for each reel one at a time
    if state == "stopping" then
        stopTimer = stopTimer - dt
        if stopTimer <= 0 then
            startBrakingNextReel()
            local anySpinning = false
            for i = 1, REEL_COUNT do
                if reels[i].spinning then anySpinning = true; break end
            end
            if anySpinning then stopTimer = STOP_DELAY end
        end
    end

    for i = 1, REEL_COUNT do
        local r = reels[i]

        -- Full-speed scroll
        if r.spinning then
            r.offset = r.offset + SPIN_SPEED * dt
            local maxOffset = #r.strip * SYMBOL_H
            if r.offset >= maxOffset then r.offset = r.offset % maxOffset end
        end

        -- Ease-out deceleration (quartic)
        if r.braking then
            r.brakeTimer = r.brakeTimer + dt
            local t    = math.min(r.brakeTimer / BRAKE_DURATION, 1)
            local ease = 1 - (1 - t) ^ 4
            r.offset   = r.brakeStart + (r.brakeTarget - r.brakeStart) * ease
            if t >= 1 then
                r.braking  = false
                r.offset   = r.brakeTarget
                r.bounceT  = 0     -- kick off bounce
                stopQueue  = stopQueue - 1
                if stopQueue == 0 then
                    state = "idle"
                    local s1 = centerSymbol(reels[1])
                    local s2 = centerSymbol(reels[2])
                    local s3 = centerSymbol(reels[3])
                    if s1 == s2 and s2 == s3 then
                        lastWin        = PAYOUTS[s1] or 0
                        coins          = coins + lastWin
                        shakeTimer     = 0.6
                        coinScaleTimer = COIN_SCALE_DUR
                    end
                end
            end
        end

        -- Damped-sine bounce after landing
        if r.bounceT >= 0 then
            r.bounceT = r.bounceT + dt
            local t   = r.bounceT / BOUNCE_DURATION
            r.bounceOff = BOUNCE_AMP * math.exp(-6 * t) * math.sin(2 * math.pi * 2.5 * t)
            if r.bounceT >= BOUNCE_DURATION then
                r.bounceT   = -1
                r.bounceOff = 0
            end
        end
    end

    -- Screen shake: magnitude fades as timer runs out
    if shakeTimer > 0 then
        shakeTimer = shakeTimer - dt
        local mag  = (shakeTimer / 0.6) * 7
        shakeX     = (love.math.random() * 2 - 1) * mag
        shakeY     = (love.math.random() * 2 - 1) * mag
    else
        shakeX, shakeY = 0, 0
    end

    if coinScaleTimer > 0 then coinScaleTimer = coinScaleTimer - dt end
    if lastWin > 0        then winPulse = winPulse + dt end
end

function slotMachine.draw()
    local W, H = 1280, 720

    -- Background drawn before shake so screen edges stay filled
    love.graphics.setColor(0.08, 0.08, 0.12)
    love.graphics.rectangle("fill", 0, 0, W, H)

    -- Everything else moves with the screen shake
    love.graphics.push()
    love.graphics.translate(shakeX, shakeY)

    -- Title
    love.graphics.setFont(font)
    love.graphics.setColor(1, 0.85, 0.2)
    love.graphics.printf("SLOT ROGUELITE", 0, 40, W, "center")

    -- Coin counter with pop-scale animation
    do
        local coinText = "COINS: " .. coins
        local scale    = 1.0
        if coinScaleTimer > 0 then
            local t = coinScaleTimer / COIN_SCALE_DUR
            scale = 1 + 0.45 * math.sin(t * math.pi)  -- peaks at 1.45x
        end
        local tw = font:getWidth(coinText)
        local cy = 90 + font:getHeight() / 2
        love.graphics.push()
        love.graphics.translate(W / 2, cy)
        love.graphics.scale(scale, scale)
        love.graphics.setFont(font)
        love.graphics.setColor(1, 0.85, 0.2)
        love.graphics.print(coinText, -tw / 2, -font:getHeight() / 2)
        love.graphics.pop()
    end

    -- Outer frame
    local framepad = 24
    love.graphics.setColor(0.6, 0.5, 0.2)
    love.graphics.setLineWidth(4)
    love.graphics.rectangle("line",
        originX - framepad, originY - framepad,
        totalW + framepad * 2, totalH + framepad * 2, 8, 8)

    -- Inner frame fill
    love.graphics.setColor(0.05, 0.05, 0.08)
    love.graphics.rectangle("fill",
        originX - framepad + 2, originY - framepad + 2,
        totalW + framepad * 2 - 4, totalH + framepad * 2 - 4, 8, 8)

    -- Reels (clipped to reel area)
    love.graphics.setScissor(originX, originY, totalW, totalH)
    for i = 1, REEL_COUNT do
        local r      = reels[i]
        local rx     = originX + (i - 1) * (REEL_W + REEL_PAD)
        local subOff = r.offset % SYMBOL_H
        local reelY  = originY + r.bounceOff   -- bounce shifts whole reel column

        for row = 0, VISIBLE do
            local sym = getSymbol(r, row + 1)
            local sy  = reelY + row * SYMBOL_H - subOff

            -- Cell background
            love.graphics.setColor(0.12, 0.12, 0.18)
            love.graphics.rectangle("fill", rx, sy, REEL_W, SYMBOL_H - 2)

            -- Golden flash overlay on payline row while win is displayed
            -- row==1 is the payline (second visible row from top)
            if lastWin > 0 and row == 1 then
                local glowA = 0.1 + 0.2 * math.abs(math.sin(winPulse * math.pi * 3))
                love.graphics.setColor(1, 0.85, 0.2, glowA)
                love.graphics.rectangle("fill", rx, sy, REEL_W, SYMBOL_H - 2)
            end

            -- Only dim symbols when reel is at full spin speed
            drawSymbol(sym, rx + REEL_W / 2, sy + SYMBOL_H / 2, r.spinning)
        end

        -- Reel divider lines
        love.graphics.setColor(0.3, 0.25, 0.1)
        love.graphics.setLineWidth(2)
        if i < REEL_COUNT then
            love.graphics.line(
                rx + REEL_W + REEL_PAD / 2, originY,
                rx + REEL_W + REEL_PAD / 2, originY + totalH)
        end
    end
    love.graphics.setScissor()

    -- Centre-row payline highlight
    local lineY = originY + SYMBOL_H + SYMBOL_H / 2
    love.graphics.setColor(1, 0.85, 0.2, 0.25)
    love.graphics.rectangle("fill", originX, lineY - SYMBOL_H / 2, totalW, SYMBOL_H)
    love.graphics.setColor(1, 0.85, 0.2, 0.7)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle("line", originX, lineY - SYMBOL_H / 2, totalW, SYMBOL_H)

    -- Status text
    love.graphics.setFont(smallFont)
    local statusY = originY + totalH + 40
    if coins <= 0 and state == "idle" then
        love.graphics.setColor(0.9, 0.2, 0.2)
        love.graphics.printf("GAME OVER", 0, statusY, W, "center")
    elseif state == "idle" then
        if lastWin > 0 then
            love.graphics.setColor(1, 0.85, 0.2)
            love.graphics.printf("WINNER! +" .. lastWin .. " coins  —  Press SPACE to spin again", 0, statusY, W, "center")
        else
            love.graphics.setColor(0.6, 0.6, 0.6)
            love.graphics.printf("Press SPACE to spin  (costs " .. SPIN_COST .. " coins)", 0, statusY, W, "center")
        end
    else
        love.graphics.setColor(0.8, 0.8, 0.8)
        love.graphics.printf("Spinning...", 0, statusY, W, "center")
    end

    love.graphics.pop()  -- end shake transform
end

function slotMachine.keypressed(key)
    if key == "space" then
        if state == "idle" and coins >= SPIN_COST then
            startSpin()
            state     = "stopping"
            stopTimer = STOP_DELAY * 2  -- brief full-speed spin before braking
        end
    end
end

return slotMachine
