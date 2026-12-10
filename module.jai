#load "widgets.jai";
#load "layout.jai";

Rect :: struct{
    x, y: float;
    #overlay (x) position: [2] float;

    w, h: float;
    #overlay (w) size: [2] float;
}

Layout_Axis :: enum u8{
    X :: 0;
    Y :: 1;
}

Text_Alignment :: enum u8{
    LEFT    :: 0;
    RIGHT   :: 1;
    CENTER  :: 2;
}

Pref_Size_Kind :: enum u8{
    PIXELS       :: 0;
    TEXT_CONTENT :: 1;
    PARENT_PCT   :: 2;
    CHILDREN_SUM :: 3;
}

Pref_Size :: struct{
    kind:       Pref_Size_Kind = .PIXELS;
    value:      float;
    strictness: float;
}

State_Stack :: struct ($T: Type) {
    stack: [..] T;
    auto_pop := false;
}

Ui_State :: struct{
    // State variables
    state_table:     Table(u64, *Box);
    root_box:       *Box;
    hot_widget:     *Box;
    active_widget:  *Box;
    focused_widget: *Box;
    frame_count:     u64;

    initted := false;

    // @TODO: Initialize these from some kind of 'theme' description??
    // For now, hardcoded in the _`init_theme()'
    // Instead of color_table. We can have a struct with the base theme??
    // This one offers more flexibility though. We'll see.
    color_table: Table(string, Vector4);

    scissor_stack: [..] Rect;

    // Do we really need the state_stack note at this point??
    background_color_stack:  State_Stack(Vector4);        @state_stack
    text_color_stack:        State_Stack(Vector4);        @state_stack
    border_color_stack:      State_Stack(Vector4);        @state_stack
    parent_stack:            State_Stack(*Box);           @state_stack
    font_stack:              State_Stack(*Dynamic_Font);  @state_stack
    text_padding_stack:      State_Stack(float32);        @state_stack
    text_alignment_stack:    State_Stack(Text_Alignment); @state_stack
    child_layout_axis_stack: State_Stack(Layout_Axis);    @state_stack
    pref_width_stack:        State_Stack(Pref_Size);      @state_stack
    pref_height_stack:       State_Stack(Pref_Size);      @state_stack
    fixed_width_stack:       State_Stack(float32);        @state_stack
    fixed_height_stack:      State_Stack(float32);        @state_stack
    fixed_x_stack:           State_Stack(float32);        @state_stack // Global fixed x
    fixed_y_stack:           State_Stack(float32);        @state_stack // Global fixed y
    visual_margin_x_stack:   State_Stack(float32);        @state_stack
    visual_margin_y_stack:   State_Stack(float32);        @state_stack


    // Text Input handling
    text_input_buffer:        [..] u8;
    text_input_commit_buffer: [..] u8;
    cursor_index: int;
    cursor_shift: float32; // Shift needed to keep the cursor in sight
    commit_hash:  u64;
}

ui_state: Ui_State;

ui_begin :: (){
    if !ui_state.initted{
        ui_init_theme();
        ui_state.initted = true;
    }

    ui_per_frame_update();
}

// Calculate the layout, and do the rendering
ui_end :: () {
    root := ui_state.root_box;

    // @TODO: should we instead clear the stack at the ui_begin???
    clear_state_stacks();

    // Apply the auto layout. Calculate the size and position of each box
    for axis: enum_values_as_enum(Layout_Axis) {
        calculate_layout(root, axis);
        calculate_positions(root, axis);
    }

    // render
    render(root);

    array_reset(*ui_state.scissor_stack);
    clear_scissor();
    immediate_flush();
}

ui_init_theme :: (){
    push_tagged_color :: inline (tag: string, value: Vector4){
        table_add(*ui_state.color_table, tag, value);
    }

    push_tagged_color("background", rgba(0.131, 0.131, 0.131, 1.0));
    push_tagged_color("border",     rgba(0.78, 0.78, 0.78, 1.0));
    push_tagged_color("text",       rgba(0.9, 0.9, 0.9, 1.0));
    push_tagged_color("hover",      rgba(1.0, 1.0, 1.0, 1.0));
    push_tagged_color("focus",      rgba(0, 0.584, 0.89, 1.0));
}

ui_per_frame_update :: (){
    using ui_state;

    mouse_prev_x = mouse_x;
    mouse_prev_y = mouse_y;

    ok: bool;
    mouse_x, mouse_y, ok = get_mouse_pointer_position();
    assert(ok);

    mouse_left_state  = ui_get_key_state(.MOUSE_BUTTON_LEFT);
    mouse_right_state = ui_get_key_state(.MOUSE_BUTTON_RIGHT);

    // Clear out unused box states from the state_table!
    for value, key: state_table{
        if value.last_seen_frame < ui_state.frame_count{
            table_remove(*state_table, key);
        }
    }

    // 
    // @TODO @TODO @TODO
    // Iterate the tree to find the hot box
    // What if the hot box is not in the same place for this frame??
    // Should we be doing this at the end of the frame?
    // But then if the hot box is not called the next frame the actual hot box
    // will be delayed for one frame
    // 

    hot_widget = null;
    b := ui_state.root_box;
    while b {
        if b.flags & .CLICKABLE {
            hovering := is_inside(xx mouse_x, xx mouse_y, b.rect);
            if hovering then hot_widget = b;
        }
        b = dll_next_node_pre(b);
    }

    frame_count += 1;
}

render :: (root: *Box){
    // Iterate the tree depth first
    b := root;
    while b {
        w := Vector2.{b.fixed_size.x - 2*b.visual_margin.x, 0};
        h := Vector2.{0, b.fixed_size.y - 2*b.visual_margin.y};
        p0 := Vector2.{b.rect.x + b.visual_margin.x, b.rect.y + b.visual_margin.y};
        p1 := p0 + w;
        p2 := p0 + w + h;
        p3 := p0 + h;

        if b.flags & .CLIP{
            r := Rect.{b.rect.x, b.rect.y, b.fixed_size.x, b.fixed_size.y};
            push_scissor(r);
        }

        // Render background
        if b.flags & .DRAW_BACKGROUND{
            set_shader_for_color(true);
            immediate_quad(p0, p1, p2, p3, b.background_color);

            // Render hover-effect, which is basically mixing the hover color.
            is_hot := ui_state.hot_widget == b;
            if is_hot{
                set_shader_for_color(true);
                _, color := table_find(*ui_state.color_table, "hover");
                color.w = 0.05;
                immediate_quad(p0, p1, p2, p3, color);
            }

            is_focused := ui_state.focused_widget == b;
            if is_focused {
                set_shader_for_color(true);
                _, color := table_find(*ui_state.color_table, "focus");
                color.w = 0.25;
                immediate_quad(p0, p1, p2, p3, color);
            }
        }



        {
            // Render text
            text_position := box_text_position(*ui_state, b);
            if b.text != ""{
                set_shader_for_text();
                draw_text(b.font, xx text_position.x, xx text_position.y, b.text, b.text_color);
            }

            // If this is a TEXT_INPUT and focused_widget we want to draw a cursor at the cursor_index
            if b.flags & .TEXT_INPUT && ui_state.focused_widget == b {
                set_shader_for_color(true);

                sliced := slice(b.text, 0, ui_state.cursor_index);
                offset := Vector2.{cast(float32)prepare_text(b.font, sliced), cast(float32)-b.font.character_height};

                cursor_width := get_cursor_width(*ui_state, xx b.font.em_width);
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

        { // Update scissor stack
            next, pop_count := dll_next_node_pre(b);
            temp := b;
            for 0..pop_count-1{
                if !temp break;
                if temp.flags & .CLIP {
                    pop_scissor();
                }

                temp = temp.parent;
            }

            b = next;
        }
    }
}

ui_handle_input_event :: (e: Input.Event) {
    if e.type == .KEYBOARD {
        if e.key_pressed{
            if e.key_code == {
                case .BACKSPACE;
                    if ui_state.focused_widget 
                        text_input_backspace(*ui_state, e.ctrl_pressed);

                case .ENTER;
                    if ui_state.focused_widget
                        text_input_end(*ui_state);

                case .ESCAPE;
                    if ui_state.focused_widget
                        text_input_end(*ui_state);
                case .ARROW_LEFT;
                    if ui_state.focused_widget
                        text_input_move_cursor_left(*ui_state, e.ctrl_pressed);
                case .ARROW_RIGHT;
                    if ui_state.focused_widget
                        text_input_move_cursor_right(*ui_state, e.ctrl_pressed);
            }
        }
    }

    if e.type == .TEXT_INPUT {
        s := character_utf32_to_utf8(e.utf32);
        if ui_state.focused_widget{
            text_input_insert(*ui_state, s);
        }
    }
}

top :: (x: State_Stack($T)) -> T, bool{
    if x.stack.count <= 0{
        result: T;
        return result, false;
    }

    return x.stack[x.stack.count-1], true;
}

//
// Pref Size functions
//

pixels :: inline (value: float32, strictness := 0.0) -> Pref_Size{
    return .{kind = .PIXELS, value = value, strictness = strictness};
}

pct :: inline (value: float32, strictness := 0.0) -> Pref_Size{
    return .{kind = .PARENT_PCT, value = value, strictness = strictness};
}

text_content :: inline (value: float32 = 0.0, strictness := 0.0) -> Pref_Size{
    return .{kind = .TEXT_CONTENT, value = value, strictness = strictness};
}

children_sum :: inline (strictness := 0.0) -> Pref_Size{
    return .{kind = .CHILDREN_SUM, value = 0, strictness = strictness};
}

em :: inline (value: float32, strictness := 0.0) -> Pref_Size{
    font := top(ui_state.font_stack);
    assert(font != null);
    return .{kind = .PIXELS, value = font.em_width*value, strictness = strictness};
}

// Common case helper functions and macros

fill_width  :: inline (strictness := 0.0) { next_pref_width(pct(1.0, strictness)); }
fill_height :: inline (strictness := 0.0) { next_pref_height(pct(1.0, strictness)); }
fill        :: inline (strictness := 0.0) { fill_width(strictness); fill_height(strictness); }

// ui prefix for collision with Math module
ui_row :: (flags: Box_Flags = 0, identifier := 0, cs := #scope_caller, loc := #caller_location) -> Box_Signal #expand {
    next_child_layout_axis(.X);
    next_pref_width(children_sum()); next_pref_height(children_sum());
    r := make_box(flags, "", identifier, loc);
    push_parent(r);
    return r;
}

ui_col :: (flags: Box_Flags = 0, identifier := 0, cs := #scope_caller, loc := #caller_location) -> Box_Signal #expand {
    next_child_layout_axis(.Y);
    next_pref_width(children_sum()); next_pref_height(children_sum());
    r := make_box(flags, "", identifier, loc);
    push_parent(r);
    return r;
}


// 
// Should we somehow check if this is a row or col??
// Or do we not care and let the user track it
//
ui_end_row :: inline () {
    pop_parent();
}

ui_end_col :: inline () {
    pop_parent();
}

//
// Auto Generated 'State Stack' related functions and macros
// @TODO@TODO: Clean up the auto code generation.
//             There are bunch of repeated pattern that can be structured in a function or something like that.
//

//
// Calls 'array_reset' for all the state stacks.
//
clear_state_stacks :: () {
    #insert -> string {
TEMPLATE :: #string DONE
    array_reset(*ui_state.%1_stack.stack);
DONE
    #import "Compiler";
    sb: String_Builder;

    info := type_info(Ui_State);
    for info.members{
        for note: it.notes{
            if note == "state_stack"{
                name := split(it.name, "_stack")[0];
                insertion_string := sprint(TEMPLATE, name);
                append(*sb, insertion_string);
            }
        }
    }

    return builder_to_string(*sb);
};
}

//
// Pops an element from the stacks with auto pop set.
//
auto_pop_state_stacks :: () {
    #insert -> string {
TEMPLATE :: #string DONE
    if ui_state.%1_stack.auto_pop{
        pop_%1();
        ui_state.%1_stack.auto_pop = false;
    }
DONE
    #import "Compiler";
    sb: String_Builder;

    info := type_info(Ui_State);
    for info.members{
        for note: it.notes{
            if note == "state_stack"{
                name := split(it.name, "_stack")[0];
                insertion_string := sprint(TEMPLATE, name);
                append(*sb, insertion_string);
            }
        }
    }

    return builder_to_string(*sb);
};
}

#insert -> string {
TEMPLATE :: #string DONE
%1 :: (x: %2, cs := #scope_caller) #expand {
    array_add(*ui_state.%1_stack.stack, x);
    defer,scope(cs) pop(*ui_state.%1_stack.stack);
}
next_%1 :: (x: %2) #expand{
    array_add(*ui_state.%1_stack.stack, x);
    ui_state.%1_stack.auto_pop = true;
    // `defer pop(*ui_state.%1_stack.stack);
}
push_%1 :: inline (x: %2){
    array_add(*ui_state.%1_stack.stack, x);
}
pop_%1 :: inline (){
    pop(*ui_state.%1_stack.stack);
}
DONE
    #import "Compiler";
    sb: String_Builder;

    info := type_info(Ui_State);
    for info.members{
        for note: it.notes{
            if note == "state_stack"{
                name := split(it.name, "_stack")[0];
                type := (cast(*Type_Info_Struct)it.type);
                poly_type := get_type((cast(*Type_Info_Array)type.members[0].type).element_type);

                insertion_string := sprint(TEMPLATE, name, poly_type);
                append(*sb, insertion_string);
            }
        }
    }

    return builder_to_string(*sb);
}

#scope_module

// 
// Module scoped helper functions
//

find_or_create_state :: (hash: u64) -> state: *Box, created: bool{
    using ui_state;
    found, state := table_find(*state_table, hash);
    if found{
        return state, false;
    }

    state_new := New(Box);
    state_new.hash = hash;
    table_add(*state_table, hash, state_new);

    return state_new, true;
}

KNUTH_GOLDEN_RATIO_64 :: 11400714819323198485;

get_hash :: (loc: Source_Code_Location, identifier: s64) -> u64 {
    Hash :: #import "Hash";
    // Maybe we should hash the filename pointer in order to better prevent collisions.
    name_hash := Hash.djb2_hash(loc.fully_pathed_filename);
    line_hash := Hash.knuth_hash(cast,no_check(u64) loc.line_number);
    identifier_hash := Hash.knuth_hash(cast,no_check(u64) identifier);

    result := combine_hashes(name_hash, combine_hashes(line_hash, identifier_hash));
    return result;
}

combine_hashes :: (a: u64, b: u64) -> u64 #no_aoc {
    return a * KNUTH_GOLDEN_RATIO_64 + b;
}

ui_get_key_state :: (key: Input.Key_Code) -> Input.Key_Current_State {
    state := Input.input_button_states[key];
    return state;
}

is_inside :: inline (x: float, y: float, r: Rect) -> bool{
    return ((x >= r.x) && (x <= r.x + r.w) && (y >= r.y) && (y <= r.y + r.h));
}

dll_push_back :: (parent: *$T, node: *T){
    node.next = null;
    node.prev = null;

    if parent.first == null{
        parent.first = node;
        parent.last = node;
    } else{
        parent.last.next = node;
        node.prev = parent.last;
        parent.last = node;
    }
    node.parent = parent;

    parent.child_count += 1;
}

// Get the next node in pre-order traversal
dll_next_node_pre :: inline (root: *$T) -> new: *T, pop_count: int{
    pop_count := 0;
    b := root;
    if b.first{
        b = b.first;
    } else if b.next{
        b = b.next;
        pop_count = 1;
    } else {
        p := b.parent;
        pop_count += 1;
        while p != null && !p.next{
            p = p.parent;
            pop_count += 1;
        }
        

        b = ifx p != null then p.next else null;
    }

    return b, pop_count;
}

push_scissor :: (_rect: Rect) {
    using ui_state;
    rect := _rect;
    if scissor_stack{
        top := peek(scissor_stack);
        rect = intersect(rect, top);
    }

    array_add(*scissor_stack, rect);
    set_scissor(xx rect.x, xx rect.y, xx(rect.x + rect.w), xx(rect.y + rect.h));
}

pop_scissor :: () {
    using ui_state;

    pop(*scissor_stack);
    if scissor_stack {
        rect := peek(scissor_stack);
        set_scissor(xx rect.x, xx rect.y, xx(rect.x + rect.w), xx(rect.y + rect.h));
    }else clear_scissor();
}

intersect :: (a: Rect, b: Rect) -> Rect {
    x := max(a.x, b.x);
    y := max(a.y, b.y);

    w := max(min(a.x+a.w, b.x+b.w) - x, 0);
    h := max(min(a.y+a.h, b.y+b.h) - y, 0);

    rect := Rect.{x, y, w, h};
    return rect;
}

DEBUG :: true;

#import "Basic";
#import "Math";
#import "File";
#import "Hash_Table";
#import "Unicode";
#import "String";
#import "System";
#import "Hash_Table";

#import "Window_Creation";
#import "Simp";
Input :: #import "Input";

// @@TODO: Put these into Ui_State?????
mouse_x: int;
mouse_y: int;
mouse_prev_x: int;
mouse_prev_y: int;

mouse_left_state:  Input.Key_Current_State;
mouse_right_state: Input.Key_Current_State;
