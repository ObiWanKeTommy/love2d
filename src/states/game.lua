-- Game state (main gameplay loop)

local slotMachine = require("src.ui.slotmachine")

local game = {}

function game.load()
    slotMachine.load()
end

function game.update(dt)
    slotMachine.update(dt)
end

function game.draw()
    love.graphics.clear(0.08, 0.08, 0.12)
    slotMachine.draw()
end

function game.keypressed(key)
    slotMachine.keypressed(key)
end

return game
