local M = {}

---Paint the exclamation-mark warning icon used by diagnostic rows.
---@param gc table Canvas graphics context.
function M.paint(gc)
  gc.color = gc.theme.color.window_face
  gc:fillRect(Rectangle(0, 0, gc.width, gc.height))
  gc.color = gc.theme.color.text
  for y = 0, 9 do
    local half = y // 2
    gc:fillRect(Rectangle(5 - half, y + 1, 1 + half * 2, 1))
  end
  gc.color = gc.theme.color.window_face
  gc:fillRect(Rectangle(5, 4, 1, 3))
  gc:fillRect(Rectangle(5, 8, 1, 1))
end

---Add the shared warning icon canvas to a dialog.
---@param dialog Dialog Destination dialog.
---@param id? string Widget ID.
---@param label? string Dialog row label.
---@param visible? boolean Initial visibility.
---@return Dialog dialog
function M.add(dialog, id, label, visible)
  return dialog:canvas({
    id = id,
    label = label,
    width = 12,
    height = 12,
    hexpand = false,
    vexpand = false,
    autoscaling = true,
    visible = visible,
    onpaint = function(ev)
      M.paint(ev.context)
    end,
  })
end

return M
