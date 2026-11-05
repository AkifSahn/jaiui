//
// Layout Engine
//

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
                if axis == .X text_size = cast(float32)prepare_text(b.font, b.text);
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
