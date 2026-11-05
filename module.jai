#load "widgets.jai";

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

Color_Tag :: enum u8{
    BACKGROUND :: 0;
    BORDER     :: 1;
    TEXT       :: 2;
}

Tagged_Color :: struct{
    tag: Color_Tag;
    val: Vector3;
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

    // @TODO: Initialize these from some kind of 'theme' description??
    // For now, hardcoded in the _`init_theme()'
    // Instead of color_table. We can have a struct with the base theme??
    // This one offers more flexibility though. We'll see.
    color_table: Table(string, Vector4);

    // Do we really need the state_stack note at this point??
    background_color_stack:  State_Stack(Vector4);        @state_stack
    text_color_stack:        State_Stack(Vector4);        @state_stack
    border_color_stack:      State_Stack(Vector4);        @state_stack
    parent_stack:            State_Stack(*Box);           @state_stack
    font_stack:              State_Stack(*Font);          @state_stack
    text_padding_stack:      State_Stack(float32);        @state_stack
    text_alignment_stack:    State_Stack(Text_Alignment); @state_stack
    child_layout_axis_stack: State_Stack(Layout_Axis);    @state_stack
    pref_width_stack:        State_Stack(Pref_Size);      @state_stack
    pref_height_stack:       State_Stack(Pref_Size);      @state_stack
    visual_margin_x_stack:   State_Stack(float32);        @state_stack
    visual_margin_y_stack:   State_Stack(float32);        @state_stack
}

Font :: Simp.Dynamic_Font;
Dynamic_Font :: Simp.Dynamic_Font;

ui_state: Ui_State;

ui_init :: (){
    ui_init_theme();
}

ui_init_theme :: (){
    push_tagged_color :: inline (tag: string, value: Vector4){
        table_add(*ui_state.color_table, tag, value);
    }

    push_tagged_color("background", rgba(0.131, 0.131, 0.131, 1.0));
    push_tagged_color("border",     rgba(0.78, 0.78, 0.78, 1.0));
    push_tagged_color("text",       rgba(0.9, 0.9, 0.9, 1.0));
    push_tagged_color("hover",      rgba(1.0, 1.0, 1.0, 1.0));
}

ui_per_frame_update :: (){
    using ui_state;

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

    hot_widget = null;
    frame_count += 1;
}

// Layout
calculate_layout :: (root: *Box, axis: Layout_Axis){
    calculate_independent_node_layout(root, axis);
    calculate_upward_dependent_node_layout(root, axis);
    calculate_downward_dependent_node_layout(root, axis);
    enforce_size_constraints(root, axis);
}

calculate_independent_node_layout :: (root: *Box, axis: Layout_Axis){
    // Iterate the tree depth first
    b := root;
    while b{
        if b.pref_size.size[axis].kind =={
            case .PIXELS;       b.fixed_size.size[axis] = b.pref_size.size[axis].value;
            case .TEXT_CONTENT; {
                padding   := b.pref_size.size[axis].value;
                text_size: float32;
                if axis == .X text_size = cast(float32)Simp.prepare_text(b.font, b.text);
                else text_size = cast(float32) b.font.character_height;

                b.fixed_size.size[axis] = padding + text_size + 2*b.text_padding;
            }
        }

        b = dll_next_node_pre(b);
    }
}

calculate_upward_dependent_node_layout :: (root: *Box, axis: Layout_Axis){
    // Upward dependent boxes
    b := root;
    while b{
        // Do stuff...
        if b.pref_size.size[axis].kind == .PARENT_PCT{
            // Find fixed sized parent first!!
            fixed_parent := b.parent;
            while fixed_parent{
                kind := fixed_parent.pref_size.size[axis].kind;
                if kind == .PIXELS || kind == .PARENT_PCT || kind == .TEXT_CONTENT{
                    break;
                }
                fixed_parent = fixed_parent.parent;
            }

            parent_size := fixed_parent.fixed_size.size[axis];
            b.fixed_size.size[axis] = parent_size*b.pref_size.size[axis].value;
        }

        b = dll_next_node_pre(b);
    }
}

calculate_downward_dependent_node_layout :: (root: *Box, axis: Layout_Axis){
    recursive_calculate_downward :: (root: *Box, axis: Layout_Axis) -> float32{
        b := root;

        // Leaf node
        if !b.first || b.pref_size.size[axis].kind != .CHILDREN_SUM{
            return b.fixed_size.size[axis];
        }

        child := b.first;
        sum := 0.0;
        while child{
            if axis == b.child_layout_axis{
                sum += recursive_calculate_downward(child, axis);
            }else{
                sum = max(sum, recursive_calculate_downward(child, axis));
            }

            child = child.next;
        }

        b.fixed_size.size[axis] = sum;
        return sum;
    }

    // Upward dependent boxes
    b := root;
    while b{
        if b.pref_size.size[axis].kind == .CHILDREN_SUM{
            recursive_calculate_downward(b, axis);
        }

        b = dll_next_node_pre(b);
    }
}

enforce_size_constraints :: (root: *Box, axis: Layout_Axis){
    b := root;
    while b{
        // Fixup the non child-layout axis sizes first
        if axis != b.child_layout_axis{
            child := b.first;
            while child{
                fixup_size := b.fixed_size.size[axis];
                child_size := child.fixed_size.size[axis];
                d := child_size - fixup_size;
                if d > 0{
                    child.fixed_size.size[axis] -= d;
                }

                child = child.next;
            }
        }

        // Fixup the child-layout axis sizes
        if axis == b.child_layout_axis{
            total_allowed_size := b.fixed_size.size[axis];
            total_size := 0.0;
            total_weighted_size := 0.0;

            child := b.first;
            while child{
                total_size += child.fixed_size.size[axis];
                total_weighted_size += child.fixed_size.size[axis] * (1 - child.pref_size.size[axis].strictness);
                child = child.next;
            }

            // If we have violation, we should subtract some amount from each child.
            d := total_size - total_allowed_size;
            if d > 0{
                // figure out how much we can take in total
                child_fixup_sum := 0.0;
                child_fixups    := NewArray(b.child_count, float32,, temp);

                child_index := 0;
                child := b.first;
                while child{
                    fixup_size_child := child.fixed_size.size[axis]*(1 - child.pref_size.size[axis].strictness);
                    child_fixups[child_index] = fixup_size_child;
                    child_fixup_sum += fixup_size_child;

                    child_index += 1;
                    child = child.next;
                }

                // Fixup child sizes
                child_index = 0;
                child = b.first;
                while child{
                    fixup_pct := (d / total_weighted_size);
                    child.fixed_size.size[axis] -= child_fixups[child_index]*fixup_pct;

                    child_index += 1;
                    child = child.next;
                }
            }
        }

        // child := b.first;
        // while child{
        //     if child.pref_size.size[axis].kind == .PARENT_PCT{
        //         child.fixed_size.size[axis] = b.fixed_size.size[axis]*child.pref_size.size[axis].value;
        //     }
        //     child = child.next;
        // }

        b = dll_next_node_pre(b);
    }
}

calculate_positions :: (root: *Box, axis: Layout_Axis){
    // Iterate the tree depth first
    b := root;
    while b{
        // Do stuff...
        layout_position := 0.0;
        child := b.first;
        while child{
            if b.child_layout_axis == axis{
                child.rect.position[axis] = b.rect.position[axis] + layout_position;
                child.rect.size[axis] = child.fixed_size.size[axis];
                layout_position += child.fixed_size.size[axis];
            }else{
                child.rect.position[axis] = b.rect.position[axis];
                child.rect.size[axis] = child.fixed_size.size[axis];
            }
            child = child.next;
        }

        // Determine the next node in order
        b = dll_next_node_pre(b);
    }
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

        // Render background
        if b.flags & .DRAW_BACKGROUND{
            Simp.set_shader_for_color(true);
            Simp.immediate_quad(p0, p1, p2, p3, b.background_color);
        }

        // @TODO: add a scissor stack.
        if b.flags & .CLIP{
            Simp.set_scissor(xx p0.x, xx p0.y, xx p2.x, xx p2.y);
        }

        // Render text
        if b.text != ""{
            Simp.set_shader_for_text();
            text_position := box_text_position(b);
            Simp.draw_prepared_text(b.font, xx text_position.x, xx text_position.y, b.text_color);
        }

        if b.flags & .CLIP{
            Simp.clear_scissor();
        }

        // Render hover-effect, which is basically mixing the hover color.
        is_hot := ui_state.hot_widget == b;
        if is_hot{
            Simp.set_shader_for_color(true);
            _, color := table_find(*ui_state.color_table, "hover");
            color.w = 0.05;
            Simp.immediate_quad(p0, p1, p2, p3, color);
        }

        b = dll_next_node_pre(b);
    }
}

top :: (x: State_Stack($T)) -> T, bool{
    if x.stack.count <= 0{
        result: T;
        return result, false;
    }

    return x.stack[x.stack.count-1], true;
}

// Pref Size functions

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

// Auto Generated State Stack related functions and macros
// @TODO@TODO: Clean up the auto code generation.
//             There are bunch of repeated pattern that can be structured in a function or something like that.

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
%1 :: (x: %2) #expand{
    array_add(*ui_state.%1_stack.stack, x);
    `defer pop(*ui_state.%1_stack.stack);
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

find_or_create_state :: (hash: u64) -> state: *Box, created: bool{
    using ui_state;
    found, state := table_find(*state_table, hash);
    if found{
        return state, false;
    }

    state_new := New(Box);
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
dll_next_node_pre :: inline (root: *$T) -> *T{
    b := root;
    if b.first{
        b = b.first;
    } else if b.next{
        b = b.next;
    } else {
        p := b.parent;
        while p != null && !p.next{
            p = p.parent;
        }

        b = ifx p != null then p.next else null;
    }

    return b;
}


#import "Basic";
#import "Math";
#import "File";
#import "Hash_Table";
#import "Unicode";
#import "String";
#import "System";
#import "Hash_Table";

#import "Window_Creation";
Input :: #import "Input";
Simp  :: #import "Simp";

mouse_x: int;
mouse_y: int;

mouse_left_state:  Input.Key_Current_State;
mouse_right_state: Input.Key_Current_State;
