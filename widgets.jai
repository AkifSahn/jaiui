Box_Flags :: enum_flags u16{
    CLICKABLE; // A non clickable widget can not be hot or active widget.
    DRAW_TEXT;
    DRAW_BORDER;
    DRAW_BACKGROUND;
    CLIP;           // Scissor all the content of the box.
    FLOATING;       // Floating boxes can be dragged around by mouse.
    KEYBOARD_FOCUS;

    // @TODO: Factor out DRAGGABLE from the FLOATING flag. they should be seperate.
}

Box_Signal :: struct {
    #as using box:  *Box;

    clicked:  bool;
    pressed:  bool;
    released: bool;
    hovering: bool;

    dragged:    bool;
    drag_x:     s64;
    drag_y:     s64;

    wheel_delta: int; // Only returned if box is hot(hovering)

    // Pressed return or any equivalent key on a focused widget.
    returned: bool;
}

Axis_Pair :: struct ($T: Type) {
    x: T;
    y: T;
    #overlay(x) axis: [2] T;
}

Box :: struct{
    flags: Box_Flags = ---;

    hash: u64;
    first:  *Box;
    last:   *Box;
    next:   *Box;
    prev:   *Box;
    parent: *Box;

    child_count: s32;

    pref_size:      Axis_Pair(Pref_Size);
    fixed_size:     Axis_Pair(float32);
    fixed_position: Axis_Pair(float32); // Fixed position relative to the parent.

    rect: Rect   = ---; // Represents the global position, relative to the window.
    text: string = ---;

    background_color:  Vector4            = ---;
    border_color:      Vector4            = ---;
    text_color:        Vector4            = ---;
    transparency:      float32            = ---;
    font:              *Dynamic_Font      = ---;
    text_padding:      float32            = ---;
    text_alignment:    Text_Alignment     = ---;
    child_layout_axis: Layout_Axis        = ---;
    visual_margin:     Axis_Pair(float32) = ---;
    corner_radius:     float32            = ---;

    custom_draw:      Custom_Draw_Callback;
    custom_draw_data: *void;

    last_seen_frame: u64 = 0;
}

fill_width  :: inline (strictness := 0.0) { next_pref_width(pct(1.0, strictness)); }
fill_height :: inline (strictness := 0.0) { next_pref_height(pct(1.0, strictness)); }
fill        :: inline (strictness := 0.0) { fill_width(strictness); fill_height(strictness); }

// ui prefix for collision with Math module
ui_row_begin :: (identifier := 0, loc := #caller_location) -> Box_Signal {
    next_child_layout_axis(.X);
    r := make_box(0, "", identifier, loc);
    push_parent(r);
    return r;
}

ui_col_begin :: (identifier := 0, loc := #caller_location) -> Box_Signal {
    next_child_layout_axis(.Y);
    r := make_box(0, "", identifier, loc);
    push_parent(r);
    return r;
}

ui_row_end :: inline () {
    pop_parent();
}

ui_col_end :: inline () {
    pop_parent();
}

ui_row :: (identifier := 0, loc := #caller_location, sc := #scope_caller) #expand {
    ui_row_begin(identifier=identifier, loc=loc);
    defer,scope(sc) ui_row_end();
}

ui_col :: (identifier := 0, loc := #caller_location, sc := #scope_caller) #expand {
    ui_col_begin(identifier=identifier, loc=loc);
    defer,scope(sc) ui_col_end();
}



button :: (text: string, extra_flags: Box_Flags = 0, identifier := 0, loc := #caller_location) -> signal: Box_Signal{
    flags : Box_Flags = .CLICKABLE | .DRAW_BACKGROUND | .DRAW_BORDER | extra_flags;
    if text != "" flags |= .DRAW_TEXT;
    signal := make_box(flags, text, identifier, loc);

    return signal;
}

label :: (text: string, extra_flags: Box_Flags = 0, padding := 0.0, identifier := 0, loc := #caller_location) -> signal: Box_Signal {
    flags : Box_Flags = .DRAW_TEXT | extra_flags;
    signal := make_box(flags, text, identifier, loc);
    return signal;
}

spacer :: (size: Pref_Size, identifier := 0, loc := #caller_location) -> Box_Signal {
    parent := top_parent();
    axis := parent.child_layout_axis;
    if axis == .X {
        push_pref_width(size);
    }else{
        push_pref_height(size);
    }

    signal := make_box(0, "", identifier, loc);

    if axis == .X {
        pop_pref_width();
    }else{
        pop_pref_height();
    }

    return signal;
}

divider :: (size: Pref_Size, identifier := 0, loc := #caller_location) -> Box_Signal {
    parent := top_parent();
    axis := parent.child_layout_axis;
    if axis == .X {
        push_pref_height(size);
        push_pref_width(pixels(1));
    }else{
        push_pref_width(size);
        push_pref_height(pixels(1));
    }

    _, color := table_find(*ui_state.color_table, "border");
    background_color(color);
    signal := make_box(.DRAW_BACKGROUND, "", identifier, loc);

    pop_pref_width();
    pop_pref_height();

    return signal;
}

make_box :: (flags: Box_Flags, text: string, identifier := 0, loc := #caller_location) -> signal: Box_Signal{
    parent := top_parent();

    hash := get_hash(loc, identifier);
    box, created := find_or_create_state(hash);
    box.flags = flags;

    #if DEBUG
    assert(box.last_seen_frame != ui_state.frame_count, "called 'make_box' second time with the same hash in same frame, are you calculating the hash correctly??");

    box.last_seen_frame = ui_state.frame_count;

    // clear per-frame state
    box.first  = null;
    box.last   = null;
    box.next   = null;
    box.prev   = null;
    box.parent = null;
    box.child_count = 0;

    // Push to the tree structure, if parent exists.
    if parent != null{
        dll_push_back(parent, box);
    }

    // Fill in the per-frame box state
    box.child_layout_axis = top(ui_state.child_layout_axis_stack);
    box.font              = top(ui_state.font_stack);
    box.text_padding      = top(ui_state.text_padding_stack);
    box.text_alignment    = top(ui_state.text_alignment_stack);
    box.pref_size.x       = top(ui_state.pref_width_stack);
    box.pref_size.y       = top(ui_state.pref_height_stack);
    box.visual_margin.x   = top(ui_state.visual_margin_x_stack);
    box.visual_margin.y   = top(ui_state.visual_margin_y_stack);

    box.corner_radius = top(ui_state.corner_radius_stack);

    // do we need this??
    // box.rect = .{};

    // Try to get the colors from state stacks. If no color presents, use the default colors.
    // @TODO: we also want to do this for fonts??
    ok: bool;
    box.background_color, ok       = top(ui_state.background_color_stack);
    if !ok _, box.background_color = table_find(*ui_state.color_table, "background");
    
    box.text_color, ok       = top(ui_state.text_color_stack);
    if !ok _, box.text_color = table_find(*ui_state.color_table, "text");

    box.border_color, ok       = top(ui_state.border_color_stack);
    if !ok _, box.border_color = table_find(*ui_state.color_table, "border");

    box.transparency, ok    = top(ui_state.transparency_stack);
    if !ok box.transparency = 1.0;

    //
    // Stacks that may not have an element!!
    //

    if box.flags & .FLOATING {
        box.rect.x = top(ui_state.fixed_x_stack);
        box.rect.y = top(ui_state.fixed_y_stack);
    }

    // @TODO: Fixed size stacks should not set FLOATING, instead they should
    // set OVERFLOW_X or OVERFLOW_Y

    // @TODO: Rignt now there is no per-axis floating.
    box.fixed_size.x, ok = top(ui_state.fixed_width_stack);
    if ok then box.flags |= .FLOATING;

    box.fixed_size.y, ok = top(ui_state.fixed_height_stack);
    if ok then box.flags |= .FLOATING;

    // @TODO: we should be able to exclude some stacks from the auto poping.
    // e.g: If DRAW_BACKGROUND is not set, the background_color stack should not be popped etc...
    auto_pop_state_stacks();

    signal: Box_Signal;
    signal.box = box;
    if !created signal = signal_from_box(box);

    box.text = text;

    return signal;
}

signal_from_box :: (using box: *Box) -> Box_Signal{
    result: Box_Signal;
    result.box = box;

    hot    := box == ui_state.hot_widget;
    active := box == ui_state.active_widget; 
    
    if hot {
        if mouse_left_state & .START{
            ui_state.active_widget = box;
            active = true;
        }
    }

    if active{
        if mouse_left_state & .END{
            if hot then result.clicked = true;
            active = false;
            ui_state.active_widget = null;
            result.pressed = false;
        }else{
            result.pressed = true; // Actively pressing down
            result.drag_x = mouse_x - mouse_prev_x;
            result.drag_y = mouse_y - mouse_prev_y;
            if result.drag_x != 0 || result.drag_y != 0 {
                result.dragged = true;
            }
        }
    }

    if result.clicked {
        // @TODO: we should check if the box.hash is in the popup tree.
        // popup_active refers to the root of the active popup subtree
        if box.hash != ui_state.popup_active ui_state.popup_active = 0;
    }

    if hot && !active then result.wheel_delta = mouse_wheel_delta;

    return result;
}

box_text_position :: (ui_state: *Ui_State, using box: *Box) -> p: Vector2{
    result: Vector2;
    result.y = rect.y + fixed_size.y/2 + font.y_offset_for_centering;

    cursor_offset := 0.0;

    // @TODO: needs to be em based
    DEADZONE_RIGHT :: 18.0;
    DEADZONE_LEFT  :: 25.0;

    offset_x: float32;
    text_width := prepare_text(font, text);
    if text_alignment =={
        case .LEFT;
            offset_x = text_padding;
        case .RIGHT;
            offset_x = fixed_size.x - text_width - text_padding;
        case .CENTER;
            offset_x = fixed_size.x/2 - text_width/2;
    }

    result.x = rect.x + offset_x;

    // Calculate the shift amount to keep cursor in sight.
    shift := 0.0;
    if box == ui_state.focused_widget{
        cursor_x := cast(float32) (result.x + prepare_text(font, slice(text, 0, ui_state.cursor_index)));
        cursor_x += ui_state.cursor_shift;

        if cursor_x <= rect.x + DEADZONE_LEFT{
            ui_state.cursor_shift += (rect.x + DEADZONE_LEFT) - cursor_x;
        }else if cursor_x >= rect.x + rect.w - DEADZONE_RIGHT {
            ui_state.cursor_shift -= cursor_x - (rect.x + rect.w - DEADZONE_RIGHT);
        }

        shift = ifx text.count <= 0 then DEADZONE_LEFT else ui_state.cursor_shift;
    }

    result.x += shift;

    return result;
}

//
// Text input
//

text_input :: (text: string = "", extra_flags: Box_Flags = 0, identifier := 0, loc := #caller_location) -> Box_Signal {
    flags : Box_Flags = .DRAW_BACKGROUND | .DRAW_TEXT | .CLICKABLE | .CLIP | .KEYBOARD_FOCUS | extra_flags;

    box := make_box(flags, text, identifier, loc);

    box.custom_draw = custom_draw_text_input_cursor;

    if box.clicked text_input_begin(*ui_state, box);

    if ui_state.focused_widget == box.box {
        box.text.data  = ui_state.text_input_buffer.data;
        box.text.count = ui_state.text_input_buffer.count;
    }else if ui_state.commit_hash == box.hash {
        box.text.data = ui_state.text_input_commit_buffer.data;
        box.text.count = ui_state.text_input_commit_buffer.count;
        ui_state.commit_hash = 0;

        box.returned = true;
    }else{
        box.text = text;
    }

    return box;
}


text_input_number :: (ptr: *$T, id: s64 = 0, loc := #caller_location) -> Box_Signal{
    inp := text_input(tprint("%", ptr.*), identifier=id, loc=loc);
    ptr.* += cast(T)inp.wheel_delta;

    if !inp.returned return inp;

    #if type_info(T).type == .FLOAT{
        v, ok := string_to_float(inp.text);
        if ok ptr.* = cast(T) v;
    } else{
        v, ok := string_to_int(inp.text, T = T);
        if ok ptr.* = cast(T) v;
    }

    return inp;
}

custom_draw_text_input_cursor :: (ui_state: *Ui_State, b: *Box) {
    if ui_state.focused_widget == b {
        text_position := box_text_position(ui_state, b);
        set_shader_for_color(true);

        sliced := slice(b.text, 0, ui_state.cursor_index);
        offset := Vector2.{cast(float32)prepare_text(b.font, sliced), cast(float32)-(b.font.character_height+b.font.max_descender)};

        cursor_width := get_cursor_width(ui_state, xx b.font.em_width);
        h := Vector2.{cursor_width, 0.0};
        v := Vector2.{0.0, xx b.font.character_height};
        p0 := text_position + offset;
        p1 := p0 + h;
        p2 := p0 + h + v;
        p3 := p0 + v;

        // Calculate the cursor alpha value
        t := seconds_since_init()*4.0;
        raw := 0.5 * (cos(t) + 1.0);
        a   := pow(raw, 0.3);

        immediate_quad(p0, p1, p2, p3, rgba(0.8, 0.8, 0.8, xx a));
    }
}

text_input_begin :: (using ui_state: *Ui_State, box: *Box) {
    if focused_widget != null then text_input_end(ui_state);
    focused_widget = box;

    array_resize(*text_input_buffer, box.text.count);
    memcpy(text_input_buffer.data, box.text.data, box.text.count);
    cursor_index = box.text.count;
    cursor_shift = 0;
}

text_input_end :: (using ui_state: *Ui_State) {
    if !focused_widget return;

    array_resize(*text_input_commit_buffer, text_input_buffer.count);
    memcpy(text_input_commit_buffer.data, text_input_buffer.data, text_input_buffer.count);

    commit_hash = focused_widget.hash;

    focused_widget = null;
}

text_input_insert :: (using ui_state: *Ui_State, s: string) {
    if !focused_widget return;

    old := text_input_buffer.count;
    array_resize(*text_input_buffer, text_input_buffer.count + s.count, false);

    // Move the right of the cursor
    p := old-1;
    while p >= cursor_index {
        text_input_buffer[p+s.count] = text_input_buffer[p];
        p -= 1;
    }

    memcpy(text_input_buffer.data + cursor_index, s.data, s.count);

    cursor_index += s.count;
}

text_input_backspace :: (using ui_state: *Ui_State, by_word := false) {
    if !focused_widget return;
    if cursor_index <= 0 then return;

    new_cursor := ifx by_word 
                      seek_left_one_word(to_string(text_input_buffer.data, text_input_buffer.count), cursor_index)
                  else
                      seek_left_one_char(to_string(text_input_buffer.data, text_input_buffer.count), cursor_index);
    delta := cursor_index - new_cursor;

    // Move right side of the old cursor left by delta
    p := cursor_index;
    while p < text_input_buffer.count {
        text_input_buffer[p-delta] = text_input_buffer[p];
        p += 1;
    }

    text_input_buffer.count -= delta;
    cursor_index = new_cursor;
}

text_input_move_cursor_left :: (using ui_state: *Ui_State, by_word := false) {
    if !focused_widget return;
    if cursor_index <= 0 return;

    new_cursor := ifx by_word 
                      seek_left_one_word(to_string(text_input_buffer.data, text_input_buffer.count), cursor_index)
                  else
                      seek_left_one_char(to_string(text_input_buffer.data, text_input_buffer.count), cursor_index);
    cursor_index = new_cursor;
}

text_input_move_cursor_right :: (using ui_state: *Ui_State, by_word := false) {
    if !focused_widget return;

    new_cursor := ifx by_word 
                      seek_right_one_word(to_string(text_input_buffer.data, text_input_buffer.count), cursor_index)
                  else
                      seek_right_one_char(to_string(text_input_buffer.data, text_input_buffer.count), cursor_index);

    cursor_index = new_cursor;
}

seek_left_one_char :: (s: string, p: int) -> int{
    point := p - 1;
    while point > 0{
        byte := s.data[point];
        if (byte & 0xC0) != 0x80 return point;
        point -= 1;
    }

    return point;
}

seek_left_one_word :: (s: string, p: int) -> int{
    point := p - 1;

    stop_on_next_space := !is_space(s[point]);

    while point > 0{
        c := s[point];
        if !stop_on_next_space && !is_space(c) stop_on_next_space=true;
        if stop_on_next_space && is_space(c) return point+1;
        point -= 1;
    }

    return point;
}

seek_right_one_char :: (s: string, p: int) -> int{
    if p >= s.count return s.count;

    point := p;
    nbytes := 1 + trailingBytesForUTF8[s[p]];
    point += nbytes;

    return clamp(point, 0, s.count);
}

seek_right_one_word :: (s: string, p: int) -> int{
    if p >= s.count return s.count;
    point := p;

    stop_on_next_space := !is_space(s[point]);

    while point < s.count{
        c := s[point];
        if !stop_on_next_space && !is_space(c) stop_on_next_space=true;
        if stop_on_next_space && is_space(c) return point;
        point += 1;
    }

    return point;
}

get_cursor_width :: inline (using ui_state: *Ui_State, em_width: float32) -> float32{
    if cursor_index < text_input_buffer.count {
        return 2.0;
    }

    return em_width/2.0;
}

// Dropdown

dropdown :: (selected_index: *$T, list_items: []string, id := 0, loc := #caller_location) -> Box_Signal {
    opener := button(list_items[selected_index.*], identifier=id, loc=loc);

    if opener.clicked {
        ui_state.popup_active = ifx opener.hash == ui_state.popup_active then 0 else opener.hash;
    }

    if opener.hash == ui_state.popup_active {
        parent(ui_state.popup_root);

        next_child_layout_axis(.Y);
        next_fixed_width(opener.rect.w); next_pref_height(children_sum());
        next_fixed_x(opener.rect.x); next_fixed_y(opener.rect.y+opener.rect.h);

        //
        // @FIX @FIX @FIX @FIX @FIX: Hash collision
        // fix seems to be hash system overhaul.
        //

        list := make_box(.FLOATING, "");
        parent(list);

        for list_items {
            next_pref_width(children_sum()); next_pref_height(children_sum());
            ui_row(identifier=it_index);
            next_pref_width(pct(1.0)); // This goes to the 2 parent up and becomes opener.rect.w.
            if button(it, identifier=it_index).clicked {
                selected_index.* = xx it_index;

                opener.returned = true;
                ui_state.popup_active = 0;
            }
        }
    }

    return opener;
}

dropdown_enum :: (info: *Type_Info_Enum, ptr: *$T, id := 0, loc := #caller_location) -> signal: Box_Signal{
    val := cast(s64) ptr.*;
    ok, index := array_find(info.values, val);
    assert(ok); // @TODO: handle this better!!

    signal := dropdown(*index, info.names, id=id, loc=loc);
    ptr.* = cast(T) info.values[index];
    return signal;
}
