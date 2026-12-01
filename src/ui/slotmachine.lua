-- Slot machine UI component

local slotMachine = {}

-- Constants
local SYMBOLS         = { "7", "BAR", "BELL", "CHERRY", "STAR" }
local REEL_COUNT      = 3
local VISIBLE         = 3        -- symbol rows visible per reel
local SYMBOL_H        = 70
local REEL_W          = 160
local REEL_PAD        = 20
local SPIN_SPEED      = 800      -- px/s at full speed
local STOP_DELAY      = 0.35     -- seconds between each reel starting to brake
local SPIN_COST       = 10
local PAYOUTS         = { ["7"] = 100, STAR = 75, BELL = 50, BAR = 30, CHERRY = 20 }
local BRAKE_DURATION  = 0.55
local BOUNCE_DURATION = 0.45
local BOUNCE_AMP      = 9
local COIN_SCALE_DUR  = 0.4

-- rows are 1-indexed (1=top visible, 2=middle/main payline, 3=bottom)
-- mult is the payout multiplier for that payline
local PAYLINES = {
    { rows = {2, 2, 2}, color = {1.0, 0.85, 0.2}, mult = 1.0, name = "Middle"      },
    { rows = {1, 1, 1}, color = {0.3, 0.85, 1.0}, mult = 1.5, name = "Top"         },
    { rows = {3, 3, 3}, color = {0.3, 1.0, 0.45}, mult = 1.5, name = "Bottom"      },
    { rows = {1, 2, 3}, color = {1.0, 0.5,  0.1}, mult = 2.0, name = "Diagonal \\" },
    { rows = {3, 2, 1}, color = {1.0, 0.3,  0.8}, mult = 2.0, name = "Diagonal /"  },
}

local SPINS_PER_ROUND = 10

local UPGRADES = {
    { id = "lucky_cherry", name = "Lucky Cherry", icon = "CHERRY",
      desc = "Cherries pay\nout double"              },
    { id = "extra_spin",   name = "Extra Spin",   icon = "STAR",
      desc = "+2 bonus spins\nadded each round"      },
    { id = "lucky_seven",  name = "Lucky Seven",  icon = "7",
      desc = "Sevens appear\nmore frequently"        },
    { id = "gold_rush",    name = "Gold Rush",    icon = "BAR",
      desc = "All payouts\nincreased by 25%"         },
    { id = "double_down",  name = "Double Down",  icon = "BELL",
      desc = "Middle payline\npays 3x instead of 1x" },
}

-- Layout (computed in load)
local totalW, totalH
local originX, originY

-- Reel state
local reels = {}

local state     = "idle"
local stopQueue = 0
local stopTimer = 0

local coins      = 100
local winResults = {}   -- { {plIdx, amount, symbol}, ... } for the last spin
local totalWin   = 0

-- Round system
local round              = 1
local spinsLeft          = SPINS_PER_ROUND
local activeUpgrades     = {}   -- list of upgrade id strings, stacks across rounds
local offerCards         = {}   -- 3 UPGRADES indices shown on the round-complete screen
local roundCompleteDelay = 0    -- counts down after last spin before showing upgrade screen

local winPulse       = 0
local shakeTimer     = 0
local shakeX         = 0
local shakeY         = 0
local coinScaleTimer = 0

local font
local medFont
local smallFont
local topVignette   -- mesh: dark→transparent from reel top edge downward
local botVignette   -- mesh: transparent→dark toward reel bottom edge

local function makeStrip(len)
    -- Build a weighted pool; Lucky Seven stacks increase the "7" weight by +2 each.
    local sevenBoost = 0
    for _, uid in ipairs(activeUpgrades) do
        if uid == "lucky_seven" then sevenBoost = sevenBoost + 2 end
    end
    local pool = {}
    for _, sym in ipairs(SYMBOLS) do
        local w = (sym == "7") and (1 + sevenBoost) or 1
        for _ = 1, w do table.insert(pool, sym) end
    end
    local strip = {}
    for i = 1, len do
        strip[i] = pool[love.math.random(#pool)]
    end
    return strip
end

function slotMachine.load()
    font      = love.graphics.newFont(36)
    medFont   = love.graphics.newFont(22)
    smallFont = love.graphics.newFont(14)

    totalW  = REEL_COUNT * REEL_W + (REEL_COUNT - 1) * REEL_PAD
    totalH  = VISIBLE * SYMBOL_H
    originX = (1280 - totalW) / 2
    originY = (720  - totalH) / 2

    -- Vignette meshes (vertex-colour quads, created once after layout is set).
    -- "strip" topology: triangles (v1,v2,v3) and (v2,v3,v4).
    -- Vertex order: top-left, top-right, bottom-left, bottom-right.
    local vigH = math.floor(totalH * 0.33)
    local ox, oy, tw, th = originX, originY, totalW, totalH
    topVignette = love.graphics.newMesh({
        { ox,    oy,       0, 0, 0, 0, 0, 0.82 },
        { ox+tw, oy,       1, 0, 0, 0, 0, 0.82 },
        { ox,    oy+vigH,  0, 1, 0, 0, 0, 0    },
        { ox+tw, oy+vigH,  1, 1, 0, 0, 0, 0    },
    }, "strip")
    botVignette = love.graphics.newMesh({
        { ox,    oy+th-vigH, 0, 0, 0, 0, 0, 0    },
        { ox+tw, oy+th-vigH, 1, 0, 0, 0, 0, 0    },
        { ox,    oy+th,      0, 1, 0, 0, 0, 0.82 },
        { ox+tw, oy+th,      1, 1, 0, 0, 0, 0.82 },
    }, "strip")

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

-- row is 1-indexed: 1=top visible, 2=middle, 3=bottom
-- Used for visual rendering — returns symbol that starts at or above this row.
local function getSymbol(reel, row)
    local stripLen  = #reel.strip
    local cellIndex = math.floor(reel.offset / SYMBOL_H) + row
    cellIndex = ((cellIndex - 1) % stripLen) + 1
    return reel.strip[cellIndex]
end

-- Payline detection — returns the symbol whose centre covers the given visible row.
-- Correct even when the reel is stopped at a partial (between-symbol) offset.
local function getPaylineSymbol(reel, row)
    local centerY   = (row - 1) * SYMBOL_H + SYMBOL_H / 2   -- px from reel top
    local stripLen  = #reel.strip
    local cellIndex = math.floor((reel.offset + centerY) / SYMBOL_H) + 1
    cellIndex = ((cellIndex - 1) % stripLen) + 1
    return reel.strip[cellIndex]
end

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

-- Draw all 5 paylines. winSet: table keyed by plIdx for currently winning lines,
-- or nil to draw everything at idle-dimmed opacity.
local function drawPaylines(winSet)
    local framepad = 24
    local leftX  = originX - framepad - 22
    local rightX = originX + totalW + framepad + 12

    for pi, pl in ipairs(PAYLINES) do
        local isWinner = winSet and winSet[pi]

        local lineA, markerA, lw
        if winSet then
            if isWinner then
                -- Winning line pulses brightly
                lineA   = 0.65 + 0.3 * math.abs(math.sin(winPulse * math.pi * 3))
                markerA = lineA
                lw      = 3
            else
                -- Losing lines fade to background
                lineA   = 0.08
                markerA = 0.08
                lw      = 1.5
            end
        else
            -- No win yet / spinning: all lines shown dimly
            lineA   = 0.28
            markerA = 0.35
            lw      = 1.5
        end

        local c = pl.color
        love.graphics.setColor(c[1], c[2], c[3], lineA)
        love.graphics.setLineWidth(lw)

        -- Build polyline: left margin → reel centers → right margin
        local pts = {}
        local ly1 = originY + (pl.rows[1] - 1) * SYMBOL_H + SYMBOL_H / 2
        table.insert(pts, leftX)
        table.insert(pts, ly1)
        for j = 1, REEL_COUNT do
            local rx = originX + (j - 1) * (REEL_W + REEL_PAD) + REEL_W / 2
            local ry = originY + (pl.rows[j] - 1) * SYMBOL_H + SYMBOL_H / 2
            table.insert(pts, rx)
            table.insert(pts, ry)
        end
        local ry3 = originY + (pl.rows[REEL_COUNT] - 1) * SYMBOL_H + SYMBOL_H / 2
        table.insert(pts, rightX)
        table.insert(pts, ry3)
        love.graphics.line(unpack(pts))

        -- Left side marker (filled bar)
        love.graphics.setColor(c[1], c[2], c[3], markerA)
        love.graphics.rectangle("fill", leftX - 12, ly1 - 9, 12, 18, 2, 2)

        -- Right side marker
        love.graphics.rectangle("fill", rightX, ry3 - 9, 12, 18, 2, 2)

        -- Payline index label inside left marker
        love.graphics.setColor(0, 0, 0, markerA)
        love.graphics.setFont(smallFont)
        love.graphics.printf(tostring(pi), leftX - 12, ly1 - 7, 12, "center")
    end
end

-- Returns the effective payout multiplier for a payline, accounting for upgrades.
local function getPaylineMult(plIdx)
    local mult = PAYLINES[plIdx].mult
    if plIdx == 1 then  -- Middle payline: Double Down adds +2 per stack
        for _, uid in ipairs(activeUpgrades) do
            if uid == "double_down" then mult = mult + 2 end
        end
    end
    return mult
end

-- Applies upgrade bonuses to a base payout amount for a given symbol.
local function applyPayoutUpgrades(amount, symbol)
    for _, uid in ipairs(activeUpgrades) do
        if uid == "lucky_cherry" and symbol == "CHERRY" then amount = amount * 2   end
        if uid == "gold_rush"                            then amount = amount * 1.25 end
    end
    return math.floor(amount)
end

local function startSpin()
    coins          = coins - SPIN_COST
    spinsLeft      = spinsLeft - 1
    coinScaleTimer = COIN_SCALE_DUR
    winResults     = {}
    totalWin       = 0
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

local function startBrakingNextReel()
    for i = 1, REEL_COUNT do
        local r = reels[i]
        if r.spinning then
            r.spinning    = false
            r.braking     = true
            r.brakeTimer  = 0
            r.brakeStart  = r.offset
            -- Snap to a clean boundary a few cells ahead, then add a random
            -- sub-cell offset so reels occasionally stop between symbols.
            local snap    = math.ceil((r.offset + SYMBOL_H * 2.5) / SYMBOL_H) * SYMBOL_H
            r.brakeTarget = snap + love.math.random(0, SYMBOL_H - 1)
            return
        end
    end
end

local function checkWins()
    winResults = {}
    totalWin   = 0
    for pi, _ in ipairs(PAYLINES) do
        local s1 = getPaylineSymbol(reels[1], PAYLINES[pi].rows[1])
        local s2 = getPaylineSymbol(reels[2], PAYLINES[pi].rows[2])
        local s3 = getPaylineSymbol(reels[3], PAYLINES[pi].rows[3])
        if s1 == s2 and s2 == s3 then
            local base   = math.floor((PAYOUTS[s1] or 0) * getPaylineMult(pi))
            local amount = applyPayoutUpgrades(base, s1)
            table.insert(winResults, { plIdx = pi, amount = amount, symbol = s1 })
            totalWin = totalWin + amount
        end
    end
    if totalWin > 0 then
        coins          = coins + totalWin
        shakeTimer     = 0.6
        coinScaleTimer = COIN_SCALE_DUR
    end
    -- If this was the last spin, schedule the upgrade screen.
    if spinsLeft == 0 then
        roundCompleteDelay = 2.2
    end
end

function slotMachine.update(dt)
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

        if r.spinning then
            r.offset = r.offset + SPIN_SPEED * dt
            local maxOffset = #r.strip * SYMBOL_H
            if r.offset >= maxOffset then r.offset = r.offset % maxOffset end
        end

        if r.braking then
            r.brakeTimer = r.brakeTimer + dt
            local t    = math.min(r.brakeTimer / BRAKE_DURATION, 1)
            local ease = 1 - (1 - t) ^ 4
            r.offset   = r.brakeStart + (r.brakeTarget - r.brakeStart) * ease
            if t >= 1 then
                r.braking  = false
                r.offset   = r.brakeTarget
                r.bounceT  = 0
                stopQueue  = stopQueue - 1
                if stopQueue == 0 then
                    state = "idle"
                    checkWins()
                end
            end
        end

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

    if shakeTimer > 0 then
        shakeTimer = shakeTimer - dt
        local mag  = (shakeTimer / 0.6) * 7
        shakeX     = (love.math.random() * 2 - 1) * mag
        shakeY     = (love.math.random() * 2 - 1) * mag
    else
        shakeX, shakeY = 0, 0
    end

    if coinScaleTimer > 0 then coinScaleTimer = coinScaleTimer - dt end
    if totalWin > 0         then winPulse = winPulse + dt end

    -- Countdown before showing the upgrade screen after the last spin of a round.
    if roundCompleteDelay > 0 then
        roundCompleteDelay = roundCompleteDelay - dt
        if roundCompleteDelay <= 0 then
            roundCompleteDelay = 0
            -- Pick 3 unique upgrade cards via Fisher-Yates shuffle.
            local avail = {}
            for i = 1, #UPGRADES do avail[i] = i end
            for i = #avail, 2, -1 do
                local j = love.math.random(i)
                avail[i], avail[j] = avail[j], avail[i]
            end
            offerCards = { avail[1], avail[2], avail[3] }
            state = "roundComplete"
        end
    end
end

local function drawRoundCompleteScreen()
    local W, H = 1280, 720

    -- Dark overlay
    love.graphics.setColor(0, 0, 0, 0.78)
    love.graphics.rectangle("fill", 0, 0, W, H)

    -- Header
    love.graphics.setFont(font)
    love.graphics.setColor(1, 0.85, 0.2)
    love.graphics.printf("ROUND " .. round .. " COMPLETE", 0, 72, W, "center")

    love.graphics.setFont(medFont)
    love.graphics.setColor(0.65, 0.65, 0.72)
    love.graphics.printf("Choose an upgrade for Round " .. (round + 1), 0, 128, W, "center")

    -- Active upgrades summary
    if #activeUpgrades > 0 then
        local names = {}
        for _, uid in ipairs(activeUpgrades) do
            for _, u in ipairs(UPGRADES) do
                if u.id == uid then table.insert(names, u.name); break end
            end
        end
        love.graphics.setFont(smallFont)
        love.graphics.setColor(0.42, 0.42, 0.50)
        love.graphics.printf("Active: " .. table.concat(names, "  •  "), 0, 162, W, "center")
    end

    -- Cards
    local CW, CH   = 235, 305
    local GAP       = 38
    local startX    = (W - (3 * CW + 2 * GAP)) / 2
    local cardY     = 192

    for slot = 1, 3 do
        local upIdx = offerCards[slot]
        if not upIdx then break end
        local up = UPGRADES[upIdx]
        local cx = startX + (slot - 1) * (CW + GAP)

        -- Drop shadow
        love.graphics.setColor(0, 0, 0, 0.55)
        love.graphics.rectangle("fill", cx + 5, cardY + 5, CW, CH, 9, 9)

        -- Card body
        love.graphics.setColor(0.10, 0.10, 0.16)
        love.graphics.rectangle("fill", cx, cardY, CW, CH, 9, 9)

        -- Outer border (dark gold)
        love.graphics.setColor(0.42, 0.34, 0.08)
        love.graphics.setLineWidth(3)
        love.graphics.rectangle("line", cx, cardY, CW, CH, 9, 9)
        -- Inner border (bright gold)
        love.graphics.setColor(0.78, 0.64, 0.18)
        love.graphics.setLineWidth(1)
        love.graphics.rectangle("line", cx + 3, cardY + 3, CW - 6, CH - 6, 7, 7)

        -- Symbol icon centred in the upper half of the card
        drawSymbol(up.icon, cx + CW / 2, cardY + 72, false)

        -- Upgrade name
        love.graphics.setFont(medFont)
        love.graphics.setColor(1, 0.88, 0.28)
        love.graphics.printf(up.name, cx, cardY + 140, CW, "center")

        -- Description (two lines)
        love.graphics.setFont(smallFont)
        love.graphics.setColor(0.72, 0.72, 0.80)
        love.graphics.printf(up.desc, cx + 12, cardY + 172, CW - 24, "center")

        -- Key badge
        local bx = cx + CW / 2 - 20
        local by = cardY + CH - 52
        love.graphics.setColor(0.20, 0.20, 0.28)
        love.graphics.rectangle("fill", bx, by, 40, 32, 5, 5)
        love.graphics.setColor(0.65, 0.52, 0.14)
        love.graphics.setLineWidth(1.5)
        love.graphics.rectangle("line", bx, by, 40, 32, 5, 5)
        love.graphics.setFont(medFont)
        love.graphics.setColor(1, 0.85, 0.2)
        love.graphics.printf(tostring(slot), cx, by + 5, CW, "center")
    end

    -- Instruction
    love.graphics.setFont(smallFont)
    love.graphics.setColor(0.40, 0.40, 0.48)
    love.graphics.printf("Press  1  2  or  3  to choose", 0, cardY + CH + 18, W, "center")
end

function slotMachine.draw()
    local W, H = 1280, 720

    love.graphics.setColor(0.08, 0.08, 0.12)
    love.graphics.rectangle("fill", 0, 0, W, H)

    love.graphics.push()
    love.graphics.translate(shakeX, shakeY)

    -- Title
    love.graphics.setFont(font)
    love.graphics.setColor(1, 0.85, 0.2)
    love.graphics.printf("SLOT ROGUELITE", 0, 40, W, "center")

    -- Coin counter with pop-scale
    do
        local coinText = "COINS: " .. coins
        local scale    = 1.0
        if coinScaleTimer > 0 then
            local t = coinScaleTimer / COIN_SCALE_DUR
            scale = 1 + 0.45 * math.sin(t * math.pi)
        end
        local tw = font:getWidth(coinText)
        love.graphics.push()
        love.graphics.translate(W / 2, 90 + font:getHeight() / 2)
        love.graphics.scale(scale, scale)
        love.graphics.setFont(font)
        love.graphics.setColor(1, 0.85, 0.2)
        love.graphics.print(coinText, -tw / 2, -font:getHeight() / 2)
        love.graphics.pop()
    end

    -- Round and spins HUD
    love.graphics.setFont(medFont)
    local spinColor = spinsLeft > 3 and {0.35, 0.90, 0.45}
                   or spinsLeft > 1 and {1.00, 0.85, 0.20}
                   or                   {1.00, 0.30, 0.30}
    love.graphics.setColor(unpack(spinColor))
    love.graphics.printf(
        "Round " .. round .. "   |   Spins: " .. spinsLeft,
        0, 142, W, "center")

    -- Metallic frame — concentric filled rects simulate a machined brass/gold bezel.
    -- Each inner rect is smaller; the visible "stack" of colour bands reads as a
    -- chamfered metal edge (dark outer → bright highlight → mid body → bright inner → dark groove).
    local framepad = 24
    local fp = framepad
    local ox, oy = originX - fp, originY - fp
    local fw, fh = totalW + fp * 2, totalH + fp * 2

    love.graphics.setColor(0,    0,    0,    0.55)  -- drop shadow
    love.graphics.rectangle("fill", ox + 4, oy + 4, fw, fh, 10, 10)

    love.graphics.setColor(0.10, 0.08, 0.02)        -- outer dark edge
    love.graphics.rectangle("fill", ox, oy, fw, fh, 10, 10)

    love.graphics.setColor(0.72, 0.60, 0.17)        -- bright highlight rim
    love.graphics.rectangle("fill", ox+3, oy+3, fw-6, fh-6, 8, 8)

    love.graphics.setColor(0.22, 0.17, 0.05)        -- main metallic body
    love.graphics.rectangle("fill", ox+6, oy+6, fw-12, fh-12, 7, 7)

    love.graphics.setColor(0.52, 0.43, 0.12)        -- inner bevel highlight
    love.graphics.rectangle("fill", ox+9, oy+9, fw-18, fh-18, 6, 6)

    love.graphics.setColor(0.08, 0.06, 0.02)        -- inner dark groove
    love.graphics.rectangle("fill", ox+13, oy+13, fw-26, fh-26, 5, 5)

    love.graphics.setColor(0.05, 0.05, 0.08)        -- content background fill
    love.graphics.rectangle("fill", ox+15, oy+15, fw-30, fh-30, 5, 5)

    -- Build winning-payline lookup for glow (nil when no wins)
    local winSet = nil
    if #winResults > 0 then
        winSet = {}
        for _, wr in ipairs(winResults) do
            winSet[wr.plIdx] = true
        end
    end

    -- Reels
    love.graphics.setScissor(originX, originY, totalW, totalH)
    for i = 1, REEL_COUNT do
        local r      = reels[i]
        local rx     = originX + (i - 1) * (REEL_W + REEL_PAD)
        local subOff = r.offset % SYMBOL_H
        local reelY  = originY + r.bounceOff

        for row = 0, VISIBLE do
            local sym  = getSymbol(r, row + 1)
            local sy   = reelY + row * SYMBOL_H - subOff
            local row1 = row + 1   -- 1-indexed row for payline lookup

            -- Cell background — middle row slightly brighter to simulate depth lighting
            local bright = (row == 1) and 1.18 or (row == 0 and 0.80 or 0.80)
            love.graphics.setColor(0.12 * bright, 0.12 * bright, 0.18 * bright)
            love.graphics.rectangle("fill", rx, sy, REEL_W, SYMBOL_H - 2)

            drawSymbol(sym, rx + REEL_W / 2, sy + SYMBOL_H / 2, r.spinning)
        end

        -- Subtle vertical texture lines within the reel column
        love.graphics.setColor(0, 0, 0, 0.10)
        love.graphics.setLineWidth(1)
        for vx = rx + 22, rx + REEL_W - 10, 22 do
            love.graphics.line(vx, originY, vx, originY + totalH)
        end

        -- Reel dividers
        love.graphics.setColor(0.3, 0.25, 0.1)
        love.graphics.setLineWidth(2)
        if i < REEL_COUNT then
            love.graphics.line(
                rx + REEL_W + REEL_PAD / 2, originY,
                rx + REEL_W + REEL_PAD / 2, originY + totalH)
        end
    end

    -- Horizontal scan lines across the whole reel window (fixed, not scrolling)
    love.graphics.setLineWidth(1)
    love.graphics.setColor(0, 0, 0, 0.07)
    for y = originY + 5, originY + totalH, 5 do
        love.graphics.line(originX, y, originX + totalW, y)
    end

    -- Bright thin separator between each cell row
    love.graphics.setColor(0.35, 0.30, 0.10, 0.45)
    love.graphics.setLineWidth(1)
    for row = 1, VISIBLE - 1 do
        local sepY = originY + row * SYMBOL_H - 1
        love.graphics.line(originX, sepY, originX + totalW, sepY)
        love.graphics.setColor(0, 0, 0, 0.5)
        love.graphics.line(originX, sepY + 1, originX + totalW, sepY + 1)
        love.graphics.setColor(0.35, 0.30, 0.10, 0.45)
    end

    -- Top and bottom vignette overlays (drawn over symbols and scan lines)
    love.graphics.setColor(1, 1, 1)   -- mesh uses its own vertex colours
    love.graphics.draw(topVignette)
    love.graphics.draw(botVignette)

    -- Winning payline glow — drawn last so it sits on top of all texture layers.
    -- Uses the same centre-based row arithmetic as getPaylineSymbol so the
    -- highlighted cell always matches the symbol that triggered the win,
    -- even when the reel stopped at a partial (between-symbol) offset.
    if winSet then
        local pulseA = 0.35 + 0.45 * math.abs(math.sin(winPulse * math.pi * 3))
        for i = 1, REEL_COUNT do
            local r        = reels[i]
            local rx       = originX + (i - 1) * (REEL_W + REEL_PAD)
            local subOff   = r.offset % SYMBOL_H
            local reelY    = originY + r.bounceOff
            local baseIdx  = math.floor(r.offset / SYMBOL_H)

            for pi, pl in ipairs(PAYLINES) do
                if winSet[pi] then
                    -- Mirror getPaylineSymbol: find the strip cell covering the
                    -- centre of pl.rows[i], then back-calculate the visual row.
                    local centerY  = (pl.rows[i] - 1) * SYMBOL_H + SYMBOL_H / 2
                    local winIdx   = math.floor((r.offset + centerY) / SYMBOL_H)
                    local visualRow = winIdx - baseIdx   -- 0-indexed draw-loop row

                    local sy = reelY + visualRow * SYMBOL_H - subOff
                    local c  = pl.color
                    -- Solid base tint
                    love.graphics.setColor(c[1], c[2], c[3], 0.22)
                    love.graphics.rectangle("fill", rx, sy, REEL_W, SYMBOL_H - 2)
                    -- Pulsing bright overlay
                    love.graphics.setColor(c[1], c[2], c[3], pulseA)
                    love.graphics.rectangle("fill", rx, sy, REEL_W, SYMBOL_H - 2)
                    -- Sharp inner border to frame the cell
                    love.graphics.setColor(c[1], c[2], c[3], 0.9)
                    love.graphics.setLineWidth(2)
                    love.graphics.rectangle("line", rx + 1, sy + 1, REEL_W - 2, SYMBOL_H - 4)
                end
            end
        end
    end

    love.graphics.setScissor()

    -- Paylines (drawn outside the scissor so they extend past the reel area)
    drawPaylines(winSet)

    -- Status text
    love.graphics.setFont(smallFont)
    local statusY = originY + totalH + 40
    if coins <= 0 and state == "idle" and spinsLeft == 0 then
        love.graphics.setColor(0.9, 0.2, 0.2)
        love.graphics.printf("GAME OVER", 0, statusY, W, "center")
    elseif state == "idle" and spinsLeft == 0 then
        love.graphics.setColor(0.65, 0.65, 0.70)
        love.graphics.printf("Round complete — preparing upgrades...", 0, statusY, W, "center")
    elseif state == "idle" then
        if #winResults == 1 then
            local wr = winResults[1]
            local c  = PAYLINES[wr.plIdx].color
            love.graphics.setColor(c[1], c[2], c[3])
            love.graphics.printf(
                "WINNER!  3x " .. wr.symbol .. "  on " .. PAYLINES[wr.plIdx].name ..
                "  (x" .. getPaylineMult(wr.plIdx) .. ")  +" .. wr.amount .. " coins" ..
                "   —   Press SPACE to spin",
                0, statusY, W, "center")
        elseif #winResults > 1 then
            love.graphics.setColor(1, 0.85, 0.2)
            love.graphics.printf(
                "JACKPOT!  " .. #winResults .. " winning paylines  +" ..
                totalWin .. " coins total   —   Press SPACE to spin",
                0, statusY, W, "center")
        else
            love.graphics.setColor(0.6, 0.6, 0.6)
            love.graphics.printf(
                "Press SPACE to spin  (costs " .. SPIN_COST .. " coins)",
                0, statusY, W, "center")
        end
    else
        love.graphics.setColor(0.8, 0.8, 0.8)
        love.graphics.printf("Spinning...", 0, statusY, W, "center")
    end

    -- Active upgrades list
    if #activeUpgrades > 0 then
        local names = {}
        for _, uid in ipairs(activeUpgrades) do
            for _, u in ipairs(UPGRADES) do
                if u.id == uid then table.insert(names, u.name); break end
            end
        end
        love.graphics.setFont(smallFont)
        love.graphics.setColor(0.38, 0.38, 0.46)
        love.graphics.printf(
            "Active upgrades:  " .. table.concat(names, "  •  "),
            0, statusY + 22, W, "center")
    end

    love.graphics.pop()

    -- Round complete upgrade screen (drawn outside the shake transform — it's an overlay)
    if state == "roundComplete" then
        drawRoundCompleteScreen()
    end
end

function slotMachine.keypressed(key)
    if state == "roundComplete" then
        local n = tonumber(key)
        if n and n >= 1 and n <= 3 and offerCards[n] then
            -- Apply the chosen upgrade
            table.insert(activeUpgrades, UPGRADES[offerCards[n]].id)
            -- Start next round
            round      = round + 1
            local bonus = 0
            for _, uid in ipairs(activeUpgrades) do
                if uid == "extra_spin" then bonus = bonus + 2 end
            end
            spinsLeft  = SPINS_PER_ROUND + bonus
            offerCards = {}
            winResults = {}
            totalWin   = 0
            state      = "idle"
        end
        return
    end

    if key == "space" then
        if state == "idle" and coins >= SPIN_COST and spinsLeft > 0 then
            startSpin()
            state     = "stopping"
            stopTimer = STOP_DELAY * 2
        end
    end
end

return slotMachine
