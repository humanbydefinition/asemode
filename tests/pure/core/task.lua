local Task = require("src.core.task")

return function(test, T)
  test("task completion cancellation errors and re-entry", function()
    local task
    local calls = 0
    task = Task.new(function(checkpoint)
      calls = calls + 1
      assert(not task:step())
      checkpoint()
      return 42
    end)
    assert(task:finish() == 42 and task.done and calls == 1)
    local canceled = Task.new(function()
      return 1
    end)
    canceled:cancel()
    assert(not canceled:step())
    local failed = Task.new(function()
      error("expected")
    end)
    T.throws(function()
      failed:step()
    end)
    assert(failed.done)
  end)
end
