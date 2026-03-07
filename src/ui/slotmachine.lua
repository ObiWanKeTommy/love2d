-- Slot machine UI component

local slotMachine = {}

function slotMachine.load()
    -- TODO: initialize reels, symbols, state
end

function slotMachine.update(dt)
    -- TODO: animate spinning reels
end

function slotMachine.draw()
    -- TODO: render reels and UI
    love.graphics.setColor(1, 1, 1)
    love.graphics.printf("Slot Machine Roguelite", 0, 340, 1280, "center")
end

function slotMachine.keypressed(key)
    -- TODO: handle spin input (e.g. space)
end

return slotMachine
