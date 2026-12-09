put_it = {
	whole = core.settings:get_bool("put_it.place_whole_stack", true),
	nodes = core.settings:get_bool("put_it.place_nodes", true),
	anywhere = core.settings:get_bool("put_it.place_anywhere", true),
	offset = core.settings:get_bool("put_it.offset", false),
	offset_margin = 0.1,
	rotate = core.settings:get("put_it.rotate") or "90"
}

if put_it.rotate ~= "none" and put_it.rotate ~= "90" and put_it.rotate ~= "360" then
	put_it.rotate = "90"
end

local block_size = 0.35
local item_size = 0.5

local solid_nodes = {
	normal = true,
	glasslike = true,
	glasslike_framed = true,
	glasslike_framed_optional = true,
	allfaces = true,
	allfaces_optional = true,
	nodebox = true,
	mesh = true
}

function put_it.kind_for(def)
	if def and def.type == "node" and solid_nodes[def.drawtype]
			and (not def.wield_image or def.wield_image == "") then
		return "block"
	end
	return "item"
end

local function shape_for(kind)
	local size = kind == "block" and block_size or item_size
	local half_height = kind == "block" and size / 2 + 0.085 or size / 11
	return size, half_height
end

local function is_put_it_entity(obj)
	local ent = obj:get_luaentity()
	return ent and ent.name and ent.name:sub(1, 7) == "put_it:"
end

local quarter = math.pi / 2
local function calc_rotation(normal, placer)
	if normal.y == 0 then
		return {x = quarter, y = core.dir_to_yaw(normal) + math.pi, z = 0}
	end

	local yaw = 0
	local look = placer:get_look_horizontal()
	if put_it.rotate == "90" then
		yaw = math.floor(look / quarter + 0.5) * quarter
	elseif put_it.rotate == "360" then
		yaw = look
	end

	return {x = (normal.y > 0) and 0 or math.pi, y = yaw, z = 0}
end

local function register_put_entity(entity_kind)
	core.register_entity("put_it:" .. entity_kind, {
		initial_properties = {
			physical = false,
			pointable = true,
			visual = "wielditem",
			wield_item = "",
			static_save = true
		},
		item_str = nil,
		rot = {x = 0, y = 0, z = 0},
		normal = {x = 0, y = 1, z = 0},
		_lift = 0,
		on_activate = function(self, staticdata)
			local data
			if staticdata and staticdata ~= "" then
				data = core.deserialize(staticdata, true)
			end
			local stack = data and data.item and ItemStack(data.item)
			if not stack or stack:is_empty() then
				self.object:remove()
				return
			end
			self.item_str = stack:to_string()
			self.normal = data.normal or {x = 0, y = 1, z = 0}
			self.rot = data.rot or {x = 0, y = data.yaw or 0, z = 0}

			local def = stack:get_definition()
			local kind = put_it.kind_for(def)
			local size, half = shape_for(kind)
			self._lift = half

			local v = data.v or 1
			if v < 4 then
				local old_lift = (v == 3 and entity_kind == "block") and block_size / 2 or 0
				self.object:set_pos(vector.add(self.object:get_pos(), vector.multiply(self.normal, half - old_lift)))
			end

			local rot = {x = self.rot.x, y = self.rot.y, z = self.rot.z}
			if kind == "item" then
				rot.x = rot.x - quarter
			end

			local hw = size / 2
			self.object:set_armor_groups({immortal = 1})
			self.object:set_rotation(rot)
			self.object:set_properties({
				wield_item = self.item_str,
				visual_size = {x = size, y = size, z = size},
				selectionbox = kind == "block"
					and {-hw, -hw, -hw, hw, hw, hw, rotate = true}
					or {-hw, -hw, -half, hw, hw, half, rotate = true},
				glow = def.light_source or 0
			})
		end,
		get_staticdata = function(self)
			return core.serialize({
				v = 4,
				item = self.item_str,
				rot = self.rot,
				normal = self.normal,
			})
		end,
		on_punch = function(self, puncher)
			if not self.item_str or not puncher or not puncher:is_player() then
				return true
			end
			local pos = self.object:get_pos()
			local name = puncher:get_player_name()
			if core.is_protected(pos, name) then
				core.record_protection_violation(pos, name)
				return true
			end
			local left = puncher:get_inventory():add_item("main", ItemStack(self.item_str))
			if not left:is_empty() then
				core.add_item(pos, left)
			end
			self.object:remove()
			return true
		end,
		on_step = function(self, dtime)
			self._timer = (self._timer or 0) + dtime
			if self._timer < 1 then
				return
			end
			self._timer = 0
			if not self.item_str then
				return
			end
			local pos = self.object:get_pos()
			if not pos then
				return
			end
			local n = self.normal
			local depth = self._lift + 0.01
			local support = vector.round({
				x = pos.x - n.x * depth,
				y = pos.y - n.y * depth,
				z = pos.z - n.z * depth
			})
			local node = core.get_node_or_nil(support)
			if not node then
				return
			end
			local def = core.registered_nodes[node.name]
			if def and not def.walkable then
				core.add_item(pos, ItemStack(self.item_str))
				self.object:remove()
			end
		end
	})
end

-- legacy
register_put_entity("item")
register_put_entity("block")

local function find_hit_point(placer, under, above)
	local eye = placer:get_pos()
	eye.y = eye.y + (placer:get_properties().eye_height or 1.47)
	local tip = vector.add(eye, vector.multiply(placer:get_look_dir(), 10))
	for hit in core.raycast(eye, tip, false, false) do
		if hit.type == "node" and vector.equals(hit.under, under) and vector.equals(hit.above, above) then
			return hit.intersection_point
		end
	end
end

function put_it.place(itemstack, placer, pointed)
	if pointed.type ~= "node" then
		return
	end

	local under, above = pointed.under, pointed.above
	local normal = {x = above.x - under.x, y = above.y - under.y, z = above.z - under.z}
	if math.abs(normal.x) + math.abs(normal.y) + math.abs(normal.z) ~= 1 then
		return
	end

	if not put_it.anywhere and normal.y ~= 1 then
		return
	end

	local def = core.registered_items[itemstack:get_name()]
	local kind = put_it.kind_for(def)
	if kind == "block" and not put_it.nodes then
		return
	end

	local under_node, above_node = core.get_node_or_nil(under), core.get_node_or_nil(above)
	if not under_node or not above_node then
		return
	end

	local under_def = core.registered_nodes[under_node.name]
	local above_def = core.registered_nodes[above_node.name]
	if not (under_def and under_def.walkable) or not (above_def and above_def.buildable_to) then
		return
	end

	local name = placer:get_player_name()
	if core.is_protected(above, name) then
		core.record_protection_violation(above, name)
		return itemstack
	end

	local size, lift = shape_for(kind)
	local pos = {x = under.x + normal.x * 0.5, y = under.y + normal.y * 0.5, z = under.z + normal.z * 0.5}
	if put_it.offset then
		local hit = find_hit_point(placer, under, above)
		local margin = math.max(put_it.offset_margin, size / 2)
		for _, axis in ipairs({"x", "y", "z"}) do
			if normal[axis] ~= 0 then
				if hit then pos[axis] = hit[axis] end
			elseif hit then
				local c = under[axis]
				pos[axis] = math.min(math.max(hit[axis], c - 0.5 + margin), c + 0.5 - margin)
			end
		end
	end
	pos = vector.add(pos, vector.multiply(normal, lift))

	for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.3)) do
		if is_put_it_entity(obj) then
			return itemstack
		end
	end

	local stack = put_it.whole and ItemStack(itemstack) or itemstack:peek_item(1)
	local data = core.serialize({
		v = 4,
		item = stack:to_string(),
		rot = calc_rotation(normal, placer),
		normal = normal
	})
	if not core.add_entity(pos, "put_it:" .. kind, data) then
		return itemstack
	end

	if not core.is_creative_enabled(name) then
		if put_it.whole then
			itemstack:clear()
		else
			itemstack:take_item(1)
		end
	end
	return itemstack
end

core.register_on_mods_loaded(function()
	for name, def in pairs(core.registered_items) do
		local skip = name == "" or name == "air" or
			name == "ignore" or name == "unknown"
			or (def.groups and def.groups.put_it_ignore)
		if not skip then
			local og = def.on_place or core.item_place
			core.override_item(name, {
				on_place = function(itemstack, placer, pointed_thing)
					if placer and placer:is_player() and placer:get_player_control().sneak then
						local res = put_it.place(itemstack, placer, pointed_thing)
						if res then
							return res
						end
					end
					return og(itemstack, placer, pointed_thing)
				end
			})
		end
	end
end)