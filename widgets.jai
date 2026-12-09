Box_Flags :: enum_flags u16{
    CLICKABLE; // A non clickable widget can not be hot or active widget.
    DRAW_TEXT;
    DRAW_BORDER;
    DRAW_BACKGROUND;
    CLIP;           // Scissor all the content of the box.
    FLOATING;       // Floating boxes can be dragged around by mouse.
    // @TODO: Factor out DRAGGABLE from the FLOATING flag. they should be seperate.

    TEXT_INPUT;     // Take text input from keyboard when focused and store in a buffer.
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
    font:              *Dynamic_Font      = ---;
    text_padding:      float32            = ---;
    text_alignment:    Text_Alignment     = ---;
    child_layout_axis: Layout_Axis        = ---;
    visual_margin:     Axis_Pair(float32) = ---;

    buffered_events: [..] Input.Event;

    // @TODO: Move these to the Ui_State. With the assumption of only one widget taking input at a time.
    // @TODO: this is temporary. We should not be holding this buffer for non-text input boxes.
    //        Instead we can allocate this at initial frame for text input boxes.
    //        but then we also need to free these buffers as well when cleaning up boxes.
    MAX_TEXT_INPUT_BUFFER_SIZE :: 1000;
    text_input_buffer: [MAX_TEXT_INPUT_BUFFER_SIZE] u8;
    text_insertion_index: int; // Cursor position

    last_seen_frame: u64 = 0;

    is_first_frame: bool;
}

top_parent :: () -> *Box {
    using ui_state;
    if parent_stack.stack.count <= 0 return null;
    return parent_stack.stack[parent_stack.stack.count-1];
}

button :: (text: string, extra_flags: Box_Flags = 0, identifier := 0, loc := #caller_location) -> signal: Box_Signal{
    flags : Box_Flags = .CLICKABLE | .DRAW_BACKGROUND | .DRAW_BORDER | extra_flags;
    if text != "" flags |= .DRAW_TEXT;
    signal := make_box(flags, text, identifier, loc);

    return signal;
}

label :: (text: string, extra_flags: Box_Flags = 0, padding := 0.0, identifier := 0, loc := #caller_location) -> signal: Box_Signal {
    // next_pref_width(pct(0.5)); next_pref_height(text_content(padding));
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

    box.rect = .{};

    // Try to get the colors from state stacks. If no color presents, use the default colors.
    // @TODO: we also want to do this for fonts??
    ok: bool;
    box.background_color, ok       = top(ui_state.background_color_stack);
    if !ok _, box.background_color = table_find(*ui_state.color_table, "background");
    
    box.text_color, ok       = top(ui_state.text_color_stack);
    if !ok _, box.text_color = table_find(*ui_state.color_table, "text");

    box.border_color, ok       = top(ui_state.border_color_stack);
    if !ok _, box.border_color = table_find(*ui_state.color_table, "border");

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

    //
    // Handling text, doing here because we need to know the box signal.
    //

    if flags & .TEXT_INPUT{
            // Also checking signal.returned because we want to keep the .text
            // as the edited text for one more frame if we hit return. The
            // caller may want to use the text it just entered.
            if ui_state.focused_widget == box || signal.returned {
                box.text.data = box.text_input_buffer.data;
            }else{
                box.text = text;
                box.text_insertion_index = box.text.count;

                // @Performance: memcpy every frame?? Ugh...
                memcpy(box.text_input_buffer.data, box.text.data, box.text.count);
            }
    } else{
        box.text = text;
    }

    return signal;
}

signal_from_box :: (using box: *Box) -> Box_Signal{
    result: Box_Signal;
    result.box = box;

    hot    := box == ui_state.hot_widget;
    active := box == ui_state.active_widget; 

    // handle buffered events
    for buffered_events {
        if it.type == .KEYBOARD {
            if it.key_code == .ENTER {
                result.returned = true;
            }
        }
    }

    array_reset(*buffered_events);
    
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

            // If we can take focus, take the focus
            if box.flags & .TEXT_INPUT {
                ui_state.focused_widget = box;
            }
        }else{
            result.pressed = true; // Actively pressing down
            result.drag_x = mouse_x - mouse_prev_x;
            result.drag_y = mouse_y - mouse_prev_y;
            if result.drag_x != 0 || result.drag_y != 0 {
                result.dragged = true;
            }
        }
    }

    return result;
}

box_text_position :: (using box: *Box) -> p: Vector2{
    result: Vector2;
    result.y = rect.y + fixed_size.y/2 + font.y_offset_for_centering;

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

    return result;
}

// Text input

text_input :: (text: string = "", extra_flags: Box_Flags = 0, identifier := 0, loc := #caller_location) -> Box_Signal {
    // @TODO: **DO NOT** hardcode this in here. Let the user decide and calculate
    // the offset in rendering part regarding the cursor position
    next_text_alignment(.RIGHT);
    flags : Box_Flags = .DRAW_BACKGROUND | .DRAW_TEXT | .CLICKABLE | .TEXT_INPUT | .CLIP | extra_flags;

    signal := make_box(flags, text, identifier, loc);

    return signal;
}

insert_text :: (using box: *Box, s: string) {
    if !box return;
    if flags & .TEXT_INPUT {
        // @TODO: Handle this better instead of just crashing
        assert(text.count+s.count <= text_input_buffer.count, "Text input buffer overflow!!");

        memcpy(text_input_buffer.data + text_insertion_index, s.data, s.count);
        text.count += s.count;
        text_insertion_index += s.count;
    }
}

backspace_character :: (using box: *Box) {
    if !box return;
    if flags & .TEXT_INPUT {
        if text.count <= 0 then return;
        // Iterate backward from the insertion point. Count num bytes to the first lead byte.
        bytes := 0;
        while bytes < text_input_buffer.count {
            byte := text_input_buffer.data[text_insertion_index - bytes - 1];
            bytes += 1;

            if (byte & 0xC0) != 0x80 {
                break;
            }
        }

        text_insertion_index -= bytes;
        text.count           -= bytes;
    }
}
