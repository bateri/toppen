-- The page of toppen: a system monitor, drawn by the terminal in its own font and theme.
--
-- The program looks at the machine, keeps what it saw and tells the page: the cards (or, on a narrow
-- pane, the gauges) draw the CPU, memory, network and disk of this moment; under them the process
-- table, with the bar that filters it; around them the status line. The page talks to the program
-- only by the calls and topics of docs/calls.md, and draws with the kit's library (`@pencere/ui`).

local kit = require("./lib/kit")
local overview = require("./parts/overview")
local status = require("./parts/status")
local tab = require("./parts/table")
local filter = require("./parts/filter")
local detail = require("./parts/detail")
local actions = require("./parts/actions")
local machine = require("./parts/machine")
local graph = require("./parts/graph")
local ports = require("./parts/ports")
local commands = require("./parts/commands")
local help = require("./parts/help")
local palette = require("./parts/palette")
local settings = require("./parts/settings")

local b, u, S, SIZE, act, lib = kit.b, kit.u, kit.S, kit.SIZE, kit.act, kit.lib

-- --- The commands --------------------------------------------------------------------------------------------
--
-- What can be done, once (parts/commands.lua): the keys, the host's list, the palette, the help and
-- the status line are made of it. The conditions are named in the table and given here; they say what
-- the page shows, and the kit keeps a field's characters its own.

commands.when = {
	-- A command about a process: there is a process to be about.
	process = function()
		return detail.target() ~= nil
	end,
	ports = function()
		return ports.state.open
	end,
	-- The GPU's card is there only where the machine has a GPU.
	gpu = function()
		return S.boot ~= nil and S.boot.features.gpu
	end,
}

local cmds = lib.commands(commands.for_library())

-- The keys changed (the settings): the host is told the commands as they are now.
act.keys_changed = function()
	cmds = lib.commands(commands.for_library())
end

-- --- The page -----------------------------------------------------------------------------------------------------

local function layout_of(width)
	if width < SIZE.narrow then
		return "narrow"
	elseif width < SIZE.medium then
		return "medium"
	end
	return "wide"
end

local function booting()
	local box = b.div():size_full():col():items_center():justify_center():gap(8):bg("background"):family("terminal")
	if S.boot_error then
		box:child(b.text("The program did not answer"):weight(650))
		box:child(b.text(S.boot_error):color("dim"):wrap():max_w(520):align("center"))
	else
		box:child(kit.spinner(20, "quiet"))
	end
	return box
end

local function render(size, now, reduce_motion)
	u:begin(size, now, reduce_motion)
	graph.begin()
	S.now, S.width, S.height = now, size.w, size.h
	S.inner = size.w - 2 * SIZE.pad
	S.layout = layout_of(size.w)
	S.short = size.h < SIZE.short
	if not S.boot then
		return u:finish(booting())
	end
	local root = b.div():size_full():col():bg("background"):color("foreground"):family("terminal")
	root:child(overview.view())
	-- What the page is for sits in one panel under the cards, of their ground and corners: the table
	-- with its bar, the ports, or the details of a card.
	local panel = b.div():grow(1):min_h(0):col():rounded(SIZE.radius):bg("raised1"):clip()
	local card = machine.view()
	if card ~= nil then
		panel:child(card)
	elseif ports.state.open then
		panel:child(ports.view())
	else
		panel:child(filter.view())
		panel:child(b.div():grow(1):min_h(0):col():child(detail.view(tab.view(detail.table_width(S.inner)))))
	end
	root:child(b.div():grow(1):min_h(0):col():px(SIZE.pad):pt(SIZE.gap):pb(SIZE.pad):child(panel))
	root:child(status.view())
	actions.view(root)
	help.view(root)
	settings.view(root)
	palette.view(root)
	cmds:write(u, root)
	return u:finish(root)
end

-- --- What the person does ---------------------------------------------------------------------------------------

-- Does the command `id`. `near` is the element a menu opens by (the button that asked).
local function command(id, near)
	if id == "pause" then
		act.toggle_pause()
	elseif id == "filter" then
		machine.close()
		if ports.state.open then
			u:focus(u:name("ports-filter", "field"))
		else
			filter.focus()
		end
	elseif id == "interval_faster" then
		act.step_interval(-1)
	elseif id == "interval_slower" then
		act.step_interval(1)
	elseif id == "palette" then
		palette.show()
	elseif id == "help" then
		help.show()
	elseif id == "settings" then
		settings.show()
	elseif id == "tree" then
		tab.mode("tree")
	elseif id == "group" then
		tab.mode("group")
	elseif id == "fold" then
		tab.fold()
	elseif id == "fold_all" then
		tab.fold_all(false)
	elseif id == "open_all" then
		tab.fold_all(true)
	elseif id == "sort_next" then
		tab.sort_step(1)
	elseif id == "sort_prev" then
		tab.sort_step(-1)
	elseif id == "reverse" then
		tab.reverse()
	elseif id == "mark" then
		tab.mark()
	elseif id == "subtree" then
		tab.subtree()
	elseif string.sub(id, 1, 5) == "card_" then
		machine.toggle(string.sub(id, 6))
	elseif id == "range_next" then
		machine.next_range()
	elseif id == "ports" then
		machine.close()
		ports.toggle()
	elseif not ports.command(id) then
		actions.command(id, near)
	end
end

act.run = command

-- The parts of the page that take the actions of their own components.
local PARTS = { tab, filter, machine, ports, detail, actions, palette, help, settings }

-- Does what an action of a component comes to: the part it is of takes it.
local function on_action(action)
	local from, kind = action.from, action.kind
	if from == "status" then
		status.action(action)
		return
	end
	for _, part in PARTS do
		if part.action(action) then
			return
		end
	end
	if from == "commands" and kind == "command" then
		command(action.id)
	elseif (from == "row-menu" or from == "signal-menu" or from == "ports-menu") and kind == "menu" then
		command(action.entry)
	elseif string.sub(from, 1, 3) == "do-" and kind == "press" then
		command(string.sub(from, 4), from)
	end
end

-- A key no component took: Esc, which goes back, and the arrows of a card's details. Whether it did something.
local function key(event)
	if u.holder ~= "page" then
		return false
	end
	local name = event.key
	if name == "escape" and machine.state.open ~= nil then
		machine.close()
		return true
	elseif name == "escape" and ports.state.open then
		ports.hide()
		return true
	elseif name == "escape" and detail.state.open then
		detail.close()
		return true
	end
	return machine.key(event) == true
end

-- The pointer is a hand over what answers a press (a button, a tab, a row, a head, a card) and the arrow elsewhere.
-- A shape the library asks for (`u:handle`, before this) stays its own: the edge of a column sizes it, and a scrim is no
-- button. (A field the host draws answers no press, so it is not asked about.)
local NOT_A_BUTTON = { edge = true, handle = true, scrim = true }

-- The inputs of the pointer: the answer to one that asks for no shape is the arrow, so the shape is asked for at each of
-- them, not only when it changes.
local POINTER_INPUTS = {
	move = true,
	leave = true,
	press = true,
	release = true,
	extra_press = true,
	extra_release = true,
	wheel = true,
	magnify = true,
	smart_magnify = true,
	rotate = true,
	swipe = true,
	pressure = true,
}
-- Where the pointer is on the page, for an input that does not say (nil off the page).
local pointer_at = nil

local function hand(at)
	-- The library has a shape of its own to keep (an edge, held or not) or the pointer is held: it is not the page's.
	if at == nil or u.cursor ~= nil or u.capture ~= nil then
		return
	end
	local name = b.layout.hit(at)
	if name == nil then
		return
	end
	local part = u:part_of(name)
	if part == nil or not NOT_A_BUTTON[part.part] then
		b.cursor("pointer")
	end
end

local function handle(event)
	-- A command waits for its key in the settings: the next key is its, whatever the key is.
	if event.type == "key" and settings.capturing() then
		settings.capture(event)
		return true
	end
	local frame, actions, taken = u:handle(event)
	for _, action in actions do
		on_action(action)
		frame = true
	end
	local kind = event.type
	if kind == "leave" then
		pointer_at = nil
	elseif POINTER_INPUTS[kind] and event.x ~= nil and event.y ~= nil then
		pointer_at = { x = event.x, y = event.y }
	end
	if kind == "move" then
		tab.pointer(tab.contains({ x = event.x, y = event.y }))
		frame = machine.pointer(event.x, event.y) or frame
	elseif kind == "leave" then
		tab.pointer(false)
		frame = machine.leave() or frame
	end
	if not taken then
		if kind == "key" then
			frame = key(event) or frame
		elseif kind == "press" then
			frame = tab.event(event) or detail.event(event) or machine.event(event) or frame
		end
	end
	if POINTER_INPUTS[kind] then
		hand(pointer_at)
	end
	return frame
end

-- --- Starting ----------------------------------------------------------------------------------------------------------

kit.call("boot", {}, function(boot, err)
	if err then
		S.boot_error = err.message or err.code
		return true
	end
	S.boot = boot
	settings.start(boot)
	status.start(boot.sampling)
	overview.start()
	tab.start()
	return true
end)

return {
	render = render,
	settle = function()
		tab.settle()
		return u:settle()
	end,
	handle = handle,
}
