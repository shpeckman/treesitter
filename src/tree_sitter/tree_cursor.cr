# src/tree_sitter/tree_cursor.cr

module TreeSitter
  # Walks a subtree step by step from the `Node` it starts on (`Node#walk`, `Tree#walk`); each step is amortized
  # O(1), unlike `Node#next_sibling`. The `goto_` methods move and return whether they could; a failed move leaves
  # the cursor where it was. The cursor never leaves its starting node.
  #
  # ```
  # cursor = tree.walk
  # if cursor.goto_first_child
  #   puts cursor.node.type
  #   puts cursor.node.type while cursor.goto_next_sibling
  # end
  # ```
  class TreeCursor
    # The tree walked.
    getter tree : Tree

    # A cursor starting on *node*.
    def initialize(node : Node)
      @tree = node.tree
      TreeSitter.allocating
      @raw = LibTreeSitter.ts_tree_cursor_new(node.to_unsafe)
    end

    # The node the cursor is on.
    def node : Node
      Node.new(LibTreeSitter.ts_tree_cursor_current_node(pointerof(@raw)), @tree)
    end

    # The field of the current node in its parent (`"key"`), `nil` when it is in none.
    def field_name : String?
      pointer = LibTreeSitter.ts_tree_cursor_current_field_name(pointerof(@raw))
      pointer.null? ? nil : String.new(pointer)
    end

    # The field id of the current node (`Language#field_id`), `nil` when it is in no field.
    def field_id : Int32?
      id = LibTreeSitter.ts_tree_cursor_current_field_id(pointerof(@raw)).to_i
      id == 0 ? nil : id
    end

    # How far the current node is below the starting node, which has depth 0.
    def depth : Int32
      LibTreeSitter.ts_tree_cursor_current_depth(pointerof(@raw)).to_i
    end

    # The current node's index in document order among the starting node's descendants, the starting node being 0.
    def descendant_index : Int32
      LibTreeSitter.ts_tree_cursor_current_descendant_index(pointerof(@raw)).to_i
    end

    # Moves to the first child.
    def goto_first_child : Bool
      LibTreeSitter.ts_tree_cursor_goto_first_child(pointerof(@raw))
    end

    # Moves to the last child; slower than `#goto_first_child`, as it visits every child.
    def goto_last_child : Bool
      LibTreeSitter.ts_tree_cursor_goto_last_child(pointerof(@raw))
    end

    # Moves to the next sibling.
    def goto_next_sibling : Bool
      LibTreeSitter.ts_tree_cursor_goto_next_sibling(pointerof(@raw))
    end

    # Moves to the previous sibling; slower than `#goto_next_sibling`.
    def goto_previous_sibling : Bool
      LibTreeSitter.ts_tree_cursor_goto_previous_sibling(pointerof(@raw))
    end

    # Moves to the parent; `false` on the starting node.
    def goto_parent : Bool
      LibTreeSitter.ts_tree_cursor_goto_parent(pointerof(@raw))
    end

    # Moves to the descendant at *index* in document order (`#descendant_index`).
    def goto_descendant(index : Int32) : Nil
      LibTreeSitter.ts_tree_cursor_goto_descendant(pointerof(@raw), index.to_u32)
    end

    # Moves to the first child that contains *byte* or starts after it; returns that child's index, `nil` when there
    # is none.
    def goto_first_child_for(byte : Int32) : Int32?
      index = LibTreeSitter.ts_tree_cursor_goto_first_child_for_byte(pointerof(@raw), byte.to_u32)
      index < 0 ? nil : index.to_i
    end

    # :ditto:
    def goto_first_child_for(point : Point) : Int32?
      index = LibTreeSitter.ts_tree_cursor_goto_first_child_for_point(pointerof(@raw), point.to_lib)
      index < 0 ? nil : index.to_i
    end

    # Starts the cursor over on *node*.
    def reset(node : Node) : Nil
      @tree = node.tree
      LibTreeSitter.ts_tree_cursor_reset(pointerof(@raw), node.to_unsafe)
    end

    # Puts the cursor where *other* is, with *other*'s starting node.
    def reset(other : TreeCursor) : Nil
      @tree = other.tree
      LibTreeSitter.ts_tree_cursor_reset_to(pointerof(@raw), other.to_unsafe)
    end

    # An independent cursor at the same place, with the same starting node.
    def dup : TreeCursor
      raw = LibTreeSitter.ts_tree_cursor_copy(pointerof(@raw))
      copy = super
      copy.raw = raw
      copy
    end

    protected def raw=(@raw : LibTreeSitter::TreeCursor)
    end

    # :nodoc:
    def to_unsafe : LibTreeSitter::TreeCursor*
      pointerof(@raw)
    end

    # :nodoc:
    def finalize
      LibTreeSitter.ts_tree_cursor_delete(pointerof(@raw))
    end
  end
end
