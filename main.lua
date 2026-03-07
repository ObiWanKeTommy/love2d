-- Slot Machine Roguelite
-- Entry point

local game = require("src.states.game")

function love.load()
    love.graphics.setDefaultFilter("nearest", "nearest")
    game.load()
end

function love.update(dt)
    game.update(dt)
end

function love.draw()
    game.draw()
end

function love.keypressed(key)
    if key == "escape" then
        love.event.quit()
    end
    if game.keypressed then
        game.keypressed(key)
    end
end
