return function(test, _T)
  test("about header animation randomizes characters and repeats full scrambles", function()
    local About = require("src.ui.about")
    local state = {}
    local calls = 0
    local function noRandomFull(max)
      calls = calls + 1
      return max == 4 and 2 or 1
    end
    assert(About.nextAnimationTarget(state, noRandomFull) == nil)
    local previous
    for _ = 1, 6 do
      local target = About.nextAnimationTarget(state, noRandomFull)
      assert(target and target >= 1 and target <= #"ASEMODE")
      assert(target ~= previous, "single-character flutters must not repeat immediately")
      previous = target
    end
    assert(calls > 0, "animation must use its random source")
    assert(About.nextAnimationTarget(state, noRandomFull) == nil)

    local stateWithRandomFull = {}
    About.nextAnimationTarget(stateWithRandomFull, noRandomFull)
    About.nextAnimationTarget(stateWithRandomFull, noRandomFull)
    About.nextAnimationTarget(stateWithRandomFull, noRandomFull)
    local function randomFull(max)
      return max == 4 and 1 or 2
    end
    assert(About.nextAnimationTarget(stateWithRandomFull, randomFull) == nil)
  end)
end
