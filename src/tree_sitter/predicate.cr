# src/tree_sitter/predicate.cr

module TreeSitter
  # :nodoc:
  struct Predicate
    enum Test
      Eq
      Match
      AnyOf
      # The node's type is the value (Helix).
      Kind
      # Both nodes start on the same row (Helix).
      SameLine
      # The node starts and ends on the same row (Helix).
      OneLine
    end

    # Predicate name → {test, negated, Lua pattern}. Directives and unknown names are absent, so they are skipped.
    TESTS = {
      "eq?"            => {Test::Eq, false, false},
      "not-eq?"        => {Test::Eq, true, false},
      "match?"         => {Test::Match, false, false},
      "not-match?"     => {Test::Match, true, false},
      "vim-match?"     => {Test::Match, false, false},
      "not-vim-match?" => {Test::Match, true, false},
      "lua-match?"     => {Test::Match, false, true},
      "not-lua-match?" => {Test::Match, true, true},
      "any-of?"        => {Test::AnyOf, false, false},
      "not-any-of?"    => {Test::AnyOf, true, false},
      "kind-eq?"       => {Test::Kind, false, false},
      "not-kind-eq?"   => {Test::Kind, true, false},
      "same-line?"     => {Test::SameLine, false, false},
      "not-same-line?" => {Test::SameLine, true, false},
      "one-line?"      => {Test::OneLine, false, false},
      "not-one-line?"  => {Test::OneLine, true, false},
    }

    # Lua class letter → regular expression range; the uppercase letter negates it.
    LUA_CLASSES = {
      'a' => "A-Za-z",
      'c' => "\\x00-\\x1f\\x7f",
      'd' => "0-9",
      'g' => "!-~",
      'l' => "a-z",
      'p' => "!-/:-@\\[-`{-~",
      's' => "\\s",
      'u' => "A-Z",
      'w' => "A-Za-z0-9",
      'x' => "0-9A-Fa-f",
    }

    getter test : Test
    getter? negated : Bool
    getter capture : Int32
    # Capture id compared against, for `#eq?` between two captures.
    getter other : Int32?
    getter values : Array(String)
    getter regex : Regex?

    def initialize(@test : Test, @negated : Bool, @capture : Int32, @other : Int32?, @values : Array(String), @regex : Regex?)
    end

    SET = "set!"

    def self.list(query : Void*, pattern : Int32) : Array(Predicate)
      found = [] of Predicate
      each_group(query, pattern) { |group| build(query, group).try { |predicate| found << predicate } }
      found
    end

    # A capture operand (`#set! @x key value`) is skipped; a key without a value maps to "".
    def self.properties(query : Void*, pattern : Int32) : Hash(String, String)
      found = {} of String => String
      each_group(query, pattern) do |group|
        head = group.first? || next
        next unless head.step_type.string? && string(query, head.value_id) == SET
        words = group[1..].select(&.step_type.string?).map { |step| string(query, step.value_id) }
        key = words.first? || next
        found[key] = words[1]? || ""
      end
      found
    end

    private def self.each_group(query : Void*, pattern : Int32, & : Array(LibTreeSitter::QueryPredicateStep) ->) : Nil
      count = 0_u32
      steps = LibTreeSitter.ts_query_predicates_for_pattern(query, pattern.to_u32, pointerof(count))
      group = [] of LibTreeSitter::QueryPredicateStep
      count.times do |index|
        step = steps[index]
        if step.step_type.done?
          yield group
          group = [] of LibTreeSitter::QueryPredicateStep
        else
          group << step
        end
      end
    end

    # `%` classes become ranges and `-` outside a set becomes a lazy `*?`.
    def self.lua(pattern : String) : String
      String.build do |io|
        inside = false
        reader = Char::Reader.new(pattern)
        while reader.has_next?
          char = reader.current_char
          if char == '%' && reader.has_next? && (letter = reader.next_char) != Char::ZERO
            if range = LUA_CLASSES[letter.downcase]?
              if inside
                io << range
              else
                io << (letter.uppercase? ? "[^" : "[") << range << ']'
              end
            else
              io << Regex.escape(letter.to_s)
            end
          else
            case char
            when '[' then inside = true
            when ']' then inside = false
            end
            io << (char == '-' && !inside ? "*?" : char.to_s)
          end
          reader.next_char
        end
      end
    end

    # A capture absent from the match passes.
    def satisfied?(captures : Slice(LibTreeSitter::QueryCapture), tree : Tree, source : Source) : Bool
      node = node_of(@capture, captures, tree) || return true
      other = @other.try { |id| node_of(id, captures, tree) || return true }
      result = case @test
               in .eq?
                 expected = other ? text_of(other, source) : @values.first? || return true
                 text_of(node, source) == expected
               in .match?
                 @regex.try(&.matches?(text_of(node, source))) || false
               in .any_of?
                 @values.includes?(text_of(node, source))
               in .kind?
                 node.type == (@values.first? || return true)
               in .same_line?
                 node.start_point.row == (other || return true).start_point.row
               in .one_line?
                 node.start_point.row == node.end_point.row
               end
      @negated ? !result : result
    end

    private def node_of(capture : Int32, captures : Slice(LibTreeSitter::QueryCapture), tree : Tree) : Node?
      captures.each do |entry|
        return Node.new(entry.node, tree) if entry.index == capture
      end
      nil
    end

    private def text_of(node : Node, source : Source) : String
      source.text(node.start_byte, node.end_byte)
    end

    private def self.build(query : Void*, group : Array(LibTreeSitter::QueryPredicateStep)) : Predicate?
      head = group.first? || return nil
      return nil unless head.step_type.string?
      test, negated, lua = TESTS[string(query, head.value_id)]? || return nil
      target = group[1]? || return nil
      return nil unless target.step_type.capture?
      rest = group[2..]? || [] of LibTreeSitter::QueryPredicateStep
      other = rest.first?.try { |step| step.step_type.capture? ? step.value_id.to_i : nil }
      values = rest.select(&.step_type.string?).map { |step| string(query, step.value_id) }
      regex = nil
      if test.match?
        source = values.first? || return nil
        regex = Regex.new(lua ? lua(source) : source) rescue return nil
      end
      new(test, negated, target.value_id.to_i, other, values, regex)
    end

    private def self.string(query : Void*, id : UInt32) : String
      length = 0_u32
      pointer = LibTreeSitter.ts_query_string_value_for_id(query, id, pointerof(length))
      String.new(pointer, length)
    end
  end
end
