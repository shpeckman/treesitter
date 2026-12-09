# src/tree_sitter/ide/indents.cr

module TreeSitter
  # The indentation an indents query (`indents.scm`) gives each line, by the rules of nvim-treesitter's
  # `indent.lua` or Helix's indenter.
  #
  # ```
  # indents = TreeSitter::Indents.new(query, tree.root, text, width: 2)
  # indents.indent(3) # => 4, or nil to keep the line's indentation
  # ```
  #
  # Widths are display columns: a tab advances to the next multiple of *tabstop*, any other character counts one
  # (see `#display_column`).
  # The nodes belong to the tree *root* came from: build a new `Indents` after each parse.
  class Indents
    # Which captures and rules an indents query follows.
    enum Convention
      # nvim-treesitter: `@indent.begin`, `@indent.end`, `@indent.align`, `@indent.dedent`, `@indent.branch`,
      # `@indent.auto`, `@indent.ignore`, `@indent.zero` (and their legacy names `@indent`, `@indent_end`,
      # `@aligned_indent`, `@dedent`, `@branch`, `@auto`, `@ignore`, `@zero_indent`).
      Nvim
      # Helix: `@indent`, `@indent.always`, `@outdent`, `@outdent.always`, `@align` with `@anchor`, `@extend` and
      # `@extend.prevent-once`.
      Helix
    end

    private LEGACY = {
      "indent"         => "indent.begin",
      "indent_end"     => "indent.end",
      "aligned_indent" => "indent.align",
      "auto"           => "indent.auto",
      "branch"         => "indent.branch",
      "dedent"         => "indent.dedent",
      "ignore"         => "indent.ignore",
      "zero_indent"    => "indent.zero",
    }

    private enum Kind
      Indent
      IndentAlways
      Outdent
      OutdentAlways
      Align
    end

    private record HelixCapture, kind : Kind, all : Bool, align : Int32

    # The indentation one line adds: Helix's `Indentation`.
    private struct Level
      @indent = 0
      @indent_always = 0
      @outdent = 0
      @outdent_always = 0
      @align : Int32? = nil

      getter indent, indent_always, outdent, outdent_always, align

      def add_capture(capture : HelixCapture) : Nil
        case capture.kind
        in .indent?
          @indent = 1 if @indent_always == 0
        in .indent_always?
          @indent_always += 1
          @indent = 0
        in .outdent?
          @outdent = 1 if @outdent_always == 0
        in .outdent_always?
          @outdent_always += 1
          @outdent = 0
        in .align?
          @align ||= capture.align
        end
      end

      def add_line(other : Level) : Nil
        return if @align
        @align = other.align
        @indent += other.indent
        @indent_always += other.indent_always
        @outdent += other.outdent
        @outdent_always += other.outdent_always
      end

      def width(unit : Int32) : Int32
        levels = Math.max(@indent + @indent_always - @outdent - @outdent_always, 0)
        (@align || 0) + levels * unit
      end
    end

    getter convention : Convention
    getter width : Int32
    getter tabstop : Int32

    @captures = {} of String => Hash(Node, Int32)
    @helix = {} of Node => Array(HelixCapture)
    @extends = {} of Node => Array(Bool)

    # Collects the captures of *query* under *root* over *source*, whose rows are *lines* (each may keep its
    # `"\n"`). *width* is the display width of one indentation level; *rows* limits the run to the nodes
    # overlapping those rows, which must cover the row asked for, the previous non-blank one and the nodes they
    # are in.
    #
    # *lines* is read, not copied: keep it unchanged while the `Indents` is in use.
    def initialize(@query : Query, @root : Node, source : Source, @lines : Indexable(String), *,
                   @convention : Convention = :nvim, width : Int32 = 4, @tabstop : Int32 = 8,
                   rows : Range(Int32, Int32)? = nil)
      @width = Math.max(width, 1)
      range = rows.try { |limit| Point.new(limit.begin, 0)..Point.new(limit.end + 1, 0) }
      if @convention.helix?
        collect_helix(source, range)
      else
        @query.each_match(@root, source, range) do |match|
          match.captures.each do |capture|
            name = LEGACY.fetch(capture.name, capture.name)
            (@captures[name] ||= {} of Node => Int32)[capture.node] = match.pattern
          end
        end
      end
    end

    # Collects the captures of *query* under *root* over *text*, the whole document.
    #
    # ```
    # TreeSitter::Indents.new(query, tree.root, text, width: 2)
    # ```
    def self.new(query : Query, root : Node, text : String, *, convention : Convention = :nvim, width : Int32 = 4,
                 tabstop : Int32 = 8, rows : Range(Int32, Int32)? = nil)
      new(query, root, StringSource.new(text), text.split('\n'), convention: convention, width: width,
        tabstop: tabstop, rows: rows)
    end

    # Returns the indentation of row *row* as a display width, or `nil` when the query keeps its indentation (or
    # *row* is outside the text).
    def indent(row : Int32) : Int32?
      return unless 0 <= row < @lines.size
      @convention.helix? ? helix_indent(row) : nvim_indent(row)
    end

    # Returns the rows of the root's children that overlap *rows*, widened to whole top-level nodes: the *rows*
    # argument that lets one `Indents` serve every row in them.
    def self.window(root : Node, rows : Range(Int32, Int32)) : Range(Int32, Int32)
      first = rows.begin
      last = rows.end
      root.each_child do |child|
        child_first = child.start_point.row
        stop = child.end_point
        child_last = stop.column.zero? && stop.row > child_first ? stop.row - 1 : stop.row
        next if child_last < rows.begin
        break if child_first > rows.end
        first = Math.min(first, child_first)
        last = Math.max(last, child_last)
      end
      first..last
    end

    # Returns the display width of the leading blanks of *line*.
    def self.indentation(line : String, tabstop : Int32 = 8) : Int32
      column = 0
      line.each_char do |char|
        case char
        when ' '  then column += 1
        when '\t' then column += tabstop - column % tabstop
        else           break
        end
      end
      column
    end

    private def line(row : Int32) : String
      @lines[row]? || ""
    end

    private def first_non_blank(row : Int32) : Int32
      text = line(row)
      index = 0
      while index < text.bytesize && (text.byte_at(index) === ' ' || text.byte_at(index) === '\t')
        index += 1
      end
      index
    end

    private def blank?(row : Int32) : Bool
      text = line(row)
      first = first_non_blank(row)
      first >= text.bytesize || text.byte_at(first) === '\r' || text.byte_at(first) === '\n'
    end

    private def indentation(row : Int32) : Int32
      Indents.indentation(line(row), @tabstop)
    end

    # Returns the display column of byte *column* of row *row*, where Helix's `@align` anchors line up. Tabs
    # advance to the next multiple of `#tabstop` and every other character counts one; override it to measure
    # wide characters.
    def display_column(row : Int32, column : Int32) : Int32
      result = 0
      line(row).byte_slice(0, column).each_char do |char|
        result += char == '\t' ? @tabstop - result % @tabstop : 1
      end
      result
    end

    private def node_at(row : Int32, column : Int32) : Node?
      point = Point.new(row, column)
      @root.descendant(point, point)
    end

    # nvim-treesitter's `indent.lua`.

    private def pattern(name : String, node : Node) : Int32?
      @captures[name]?.try(&.[node]?)
    end

    private def property(pattern : Int32, key : String) : String?
      @query.properties(pattern)[key]?
    end

    private def nvim_indent(row : Int32) : Int32?
      node = blank?(row) ? blank_line_node(row) : node_at(row, first_non_blank(row))
      return 0 unless node
      return 0 if pattern("indent.zero", node)
      start = @root.start_point
      indent = start.row == 0 && start.column == 0 ? 0 : indentation(start.row)
      processed = Set(Int32).new
      current = node
      while current
        begin_pattern = pattern("indent.begin", current)
        align_pattern = pattern("indent.align", current)
        srow = current.start_point.row
        erow = current.end_point.row
        spans = srow < row && row <= erow
        return if begin_pattern.nil? && align_pattern.nil? && spans && pattern("indent.auto", current)
        return 0 if begin_pattern.nil? && spans && pattern("indent.ignore", current)

        done = false
        should_process = !processed.includes?(srow)
        if should_process && ((pattern("indent.branch", current) && srow == row) ||
           (pattern("indent.dedent", current) && srow != row))
          indent -= @width
          done = true
        end
        in_error = should_process && current.parent.try(&.has_error?) == true
        if should_process && begin_pattern &&
           (srow != erow || in_error || property(begin_pattern, "indent.immediate")) &&
           (srow != row || property(begin_pattern, "indent.start_at_same_line"))
          indent += @width
          done = true
        end
        if in_error && align_pattern.nil?
          current.each_child do |child|
            align_pattern ||= pattern("indent.align", child)
          end
        end
        if should_process && align_pattern && (srow != erow || in_error) && srow != row
          open, open_last = delimiter(current, align_pattern, "indent.open_delimiter", 0)
          close, close_last = delimiter(current, align_pattern, "indent.close_delimiter", 1)
          if open
            open_row = open.start_point.row
            close_row = close.try(&.start_point.row)
            absolute = false
            if open_last
              indent += @width
              indent = Math.max(indent - @width, 0) if close_last && close_row && close_row < row
            elsif close_last && close_row && open_row != close_row && close_row < row
              indent = Math.max(indent - @width, 0)
            else
              increment = property(align_pattern, "indent.increment").try(&.to_i?) || 1
              indent = display_column(open_row, open.start_point.column) + increment
              absolute = true
            end
            if close_row && close_row != open_row && close_row == row &&
               property(align_pattern, "indent.avoid_last_matching_next") &&
               indent <= indentation(open_row) + @width
              indent += @width
            end
            done = true
            return indent if absolute
          end
        end
        processed << srow if done
        current = current.parent
      end
      indent
    end

    # The node that decides the indentation of blank *row*: the last one on the previous non-blank line, before a
    # trailing comment.
    private def blank_line_node(row : Int32) : Node?
      previous = row - 1
      while previous >= 0 && blank?(previous)
        previous -= 1
      end
      return node_at(row, first_non_blank(row)) if previous < 0
      text = line(previous)
      node = node_at(previous, last_non_blank(text)) || return
      if node.type.includes?("comment")
        first = node_at(previous, first_non_blank(previous))
        if first && first != node
          before = text.byte_slice(0, node.start_point.column)
          node = node_at(previous, last_non_blank(before)) || node unless before.blank?
        end
      end
      node = node_at(row, first_non_blank(row)) if pattern("indent.end", node)
      node
    end

    private def last_non_blank(text : String) : Int32
      stripped = text.rstrip
      return 0 if stripped.empty?
      stripped.bytesize - stripped[-1].bytesize
    end

    # The child of *node* that `#set! key` names (or the legacy two-character `delimiter`'s *index*-th character),
    # and whether only blanks and delimiter characters follow it on its line; *node* itself when the pattern names no
    # delimiter.
    private def delimiter(node : Node, pattern : Int32, key : String, index : Int32) : {Node?, Bool}
      type = property(pattern, key) || property(pattern, "delimiter").try(&.[index]?.try(&.to_s))
      return {node, false} unless type
      node.each_child do |child|
        next unless child.type == type
        stop = child.end_point
        rest = line(stop.row).byte_slice(stop.column)
        return {child, rest.each_char.all? { |char| char.whitespace? || type.includes?(char) }}
      end
      {nil, false}
    end

    # Helix's `treesitter_indent_for_pos`.

    private def collect_helix(source : Source, range : QueryRange?) : Nil
      @query.each_match(@root, source, range) do |match|
        anchor = nil
        added = [] of {Node, Kind, Bool}
        match.captures.each do |capture|
          kind = case capture.name
                 when "indent"         then Kind::Indent
                 when "indent.always"  then Kind::IndentAlways
                 when "outdent"        then Kind::Outdent
                 when "outdent.always" then Kind::OutdentAlways
                 when "align"          then Kind::Align
                 when "anchor"
                   anchor ||= capture.node
                   next
                 when "extend", "extend.prevent-once"
                   (@extends[capture.node] ||= [] of Bool) << (capture.name == "extend")
                   next
                 else
                   next
                 end
          scope = property(match.pattern, "scope")
          added << {capture.node, kind, scope ? scope == "all" : !(kind.indent? || kind.indent_always?)}
        end
        added.each do |node, kind, all|
          align = 0
          if kind.align?
            found = anchor || next
            align = display_column(found.start_point.row, found.start_point.column)
          end
          (@helix[node] ||= [] of HelixCapture) << HelixCapture.new(kind, all, align)
        end
      end
    end

    private def helix_indent(row : Int32) : Int32?
      position = Point.new(row, first_non_blank(row))
      node = node_at(row, position.column) || return
      if preceding = deepest_preceding(node, position)
        node = extended(node, preceding, row)
      end
      first_in_line = first_in_line(node)
      result = Level.new
      line = Level.new
      below = Level.new
      current = node
      loop do
        first = first_in_line.pop
        @helix[current]?.try &.each do |capture|
          if capture.all && first
            line.add_capture(capture)
          else
            below.add_capture(capture)
          end
        end
        parent = current.parent
        unless parent
          result.add_line(below) if current.start_point.row < row
          result.add_line(line)
          break
        end
        node_row = current.start_point.row
        parent_row = parent.start_point.row
        if node_row != parent_row
          result.add_line(below) if node_row < row
          if node_row == parent_row + 1
            below = line
          else
            result.add_line(line)
            below = Level.new
          end
          line = Level.new
        end
        current = parent
      end
      result.width(@width)
    end

    # The deepest last descendant of the last child of *node* that ends before *position*.
    private def deepest_preceding(node : Node, position : Point) : Node?
      preceding = nil
      node.each_child { |child| preceding = child if child.end_point <= position }
      while preceding && preceding.child_count > 0
        preceding = preceding.child(preceding.child_count - 1)
      end
      preceding
    end

    # The innermost node from *preceding* up to *node* (not included) whose `@extend` reaches *row*, or *node*. An
    # `@extend.prevent-once` skips the next `@extend` above it.
    private def extended(node : Node, preceding : Node, row : Int32) : Node
      prevented = false
      current = preceding
      while current && current != node
        if flags = @extends[current]?
          if flags.includes?(true)
            if prevented
              prevented = false
            elsif current.end_point.row == row ||
                  indentation(row) // @width > indentation(current.start_point.row) // @width
              return current
            end
          end
          prevented = true if flags.includes?(false)
        end
        current = current.parent
      end
      node
    end

    # For *node* and each of its ancestors, root first, whether it is the first node on its line.
    private def first_in_line(node : Node) : Array(Bool)
      flags = [] of Bool?
      current = node
      while current
        previous = current.previous_sibling
        flags << previous.try(&.end_point.row.!=(current.start_point.row))
        current = current.parent
      end
      parent_first = true
      flags.reverse.map do |flag|
        next parent_first if flag.nil?
        parent_first = flag
      end
    end
  end
end
