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
      # An ancestor's type is one of the values (Neovim).
      HasAncestor
      # The parent's type is one of the values (Neovim).
      HasParent
      # The node's text contains one of the values (Neovim).
      Contains
    end

    # Predicate name → {test, negated, Lua pattern, any node}. Directives and unknown names are absent, so they are
    # skipped. A quantified capture passes when all of its nodes pass, or with an `any-` name when one of them does.
    TESTS = {
      "eq?"                => {Test::Eq, false, false, false},
      "not-eq?"            => {Test::Eq, true, false, false},
      "any-eq?"            => {Test::Eq, false, false, true},
      "any-not-eq?"        => {Test::Eq, true, false, true},
      "match?"             => {Test::Match, false, false, false},
      "not-match?"         => {Test::Match, true, false, false},
      "any-match?"         => {Test::Match, false, false, true},
      "any-not-match?"     => {Test::Match, true, false, true},
      "vim-match?"         => {Test::Match, false, false, false},
      "not-vim-match?"     => {Test::Match, true, false, false},
      "any-vim-match?"     => {Test::Match, false, false, true},
      "any-not-vim-match?" => {Test::Match, true, false, true},
      "lua-match?"         => {Test::Match, false, true, false},
      "not-lua-match?"     => {Test::Match, true, true, false},
      "any-lua-match?"     => {Test::Match, false, true, true},
      "any-not-lua-match?" => {Test::Match, true, true, true},
      "any-of?"            => {Test::AnyOf, false, false, false},
      "not-any-of?"        => {Test::AnyOf, true, false, false},
      "kind-eq?"           => {Test::Kind, false, false, false},
      "not-kind-eq?"       => {Test::Kind, true, false, false},
      "same-line?"         => {Test::SameLine, false, false, false},
      "not-same-line?"     => {Test::SameLine, true, false, false},
      "one-line?"          => {Test::OneLine, false, false, false},
      "not-one-line?"      => {Test::OneLine, true, false, false},
      "has-ancestor?"      => {Test::HasAncestor, false, false, false},
      "not-has-ancestor?"  => {Test::HasAncestor, true, false, false},
      "has-parent?"        => {Test::HasParent, false, false, false},
      "not-has-parent?"    => {Test::HasParent, true, false, false},
      "contains?"          => {Test::Contains, false, false, false},
      "not-contains?"      => {Test::Contains, true, false, false},
    }

    # One use of a predicate registered with `Query#predicate`: its *name*, its first capture operand, if any, and
    # its string operands in order.
    record Call, name : String, capture : Int32?, values : Array(String)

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
    # Whether one node of a quantified capture passing is enough.
    getter? any : Bool
    getter capture : Int32
    # Capture id compared against, for `#eq?` between two captures.
    getter other : Int32?
    getter values : Array(String)
    getter regex : Regex?

    def initialize(@test : Test, @negated : Bool, @any : Bool, @capture : Int32, @other : Int32?, @values : Array(String), @regex : Regex?)
    end

    SET = "set!"

    # The built-in predicates of *pattern*, without those named in *custom*.
    def self.list(query : Void*, pattern : Int32, custom : Enumerable(String) = [] of String) : Array(Predicate)
      found = [] of Predicate
      each_group(query, pattern) do |group|
        head = group.first? || next
        next if head.step_type.string? && custom.includes?(string(query, head.value_id))
        build(query, group).try { |predicate| found << predicate }
      end
      found
    end

    # The uses in *pattern* of the predicates named in *custom*.
    def self.calls(query : Void*, pattern : Int32, custom : Enumerable(String)) : Array(Call)
      found = [] of Call
      each_group(query, pattern) do |group|
        head = group.first? || next
        next unless head.step_type.string?
        name = string(query, head.value_id)
        next unless custom.includes?(name)
        capture = group[1..].find(&.step_type.capture?).try(&.value_id.to_i)
        values = group[1..].select(&.step_type.string?).map { |step| string(query, step.value_id) }
        found << Call.new(name, capture, values)
      end
      found
    end

    # The `#set!` groups of *pattern* in order: the capture the setting is for (`#set! @x key value`), if any, the
    # key and the value: "" for a key without one, `@name` for a capture (`#set! @x url @x`).
    def self.settings(query : Void*, pattern : Int32, names : Array(String)) : Array({String?, String, String})
      found = [] of {String?, String, String}
      each_group(query, pattern) do |group|
        head = group.first? || next
        next unless head.step_type.string? && string(query, head.value_id) == SET
        operands = group[1..]
        capture = nil
        if (first = operands.first?) && first.step_type.capture?
          capture = names[first.value_id]
          operands = operands[1..]
        end
        key_step = operands.first? || next
        next unless key_step.step_type.string?
        value = operands[1]?.try do |step|
          step.step_type.capture? ? "@#{names[step.value_id]}" : string(query, step.value_id)
        end
        found << {capture, string(query, key_step.value_id), value || ""}
      end
      found
    end

    # `#is?`/`#is-not?` groups: an optional capture, a key and an optional value.
    def self.property_predicates(query : Void*, pattern : Int32, names : Array(String)) : Array(Query::PropertyPredicate)
      found = [] of Query::PropertyPredicate
      each_group(query, pattern) do |group|
        head = group.first? || next
        next unless head.step_type.string?
        positive = case string(query, head.value_id)
                   when "is?"     then true
                   when "is-not?" then false
                   else                next
                   end
        capture = group[1..].find(&.step_type.capture?).try { |step| names[step.value_id] }
        words = group[1..].select(&.step_type.string?).map { |step| string(query, step.value_id) }
        key = words.first? || next
        found << Query::PropertyPredicate.new(key, words[1]?, capture, positive)
      end
      found
    end

    # Groups whose name ends in `!`, except `#set!`.
    def self.directives(query : Void*, pattern : Int32, names : Array(String)) : Array(Query::Directive)
      found = [] of Query::Directive
      each_group(query, pattern) do |group|
        head = group.first? || next
        next unless head.step_type.string?
        name = string(query, head.value_id)
        next unless name.ends_with?('!') && name != SET
        captures = group[1..].select(&.step_type.capture?).map { |step| names[step.value_id] }
        values = group[1..].select(&.step_type.string?).map { |step| string(query, step.value_id) }
        found << Query::Directive.new(name, captures, values)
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

    # A capture absent from the match passes. Two-capture tests pair the nodes of both captures in order.
    def satisfied?(captures : Slice(LibTreeSitter::QueryCapture), tree : Tree, source : Source) : Bool
      if id = @other
        firsts = nodes_of(@capture, captures, tree)
        seconds = nodes_of(id, captures, tree)
        return true if firsts.empty? || seconds.empty?
        Math.min(firsts.size, seconds.size).times do |index|
          passed = check(firsts[index], seconds[index], source)
          return passed if passed == @any
        end
        !@any && firsts.size == seconds.size
      else
        seen = false
        captures.each do |entry|
          next unless entry.index == @capture
          seen = true
          passed = check(Node.new(entry.node, tree), nil, source)
          return passed if passed == @any
        end
        !(seen && @any)
      end
    end

    private def check(node : Node, other : Node?, source : Source) : Bool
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
               in .has_ancestor?
                 ancestor = node.parent
                 found = false
                 while ancestor
                   break found = true if @values.includes?(ancestor.type)
                   ancestor = ancestor.parent
                 end
                 found
               in .has_parent?
                 node.parent.try { |parent| @values.includes?(parent.type) } || false
               in .contains?
                 text = text_of(node, source)
                 @values.any? { |value| text.includes?(value) }
               end
      result != @negated
    end

    private def nodes_of(capture : Int32, captures : Slice(LibTreeSitter::QueryCapture), tree : Tree) : Array(Node)
      captures.compact_map { |entry| Node.new(entry.node, tree) if entry.index == capture }
    end

    private def text_of(node : Node, source : Source) : String
      source.text(node.start_byte, node.end_byte)
    end

    private def self.build(query : Void*, group : Array(LibTreeSitter::QueryPredicateStep)) : Predicate?
      head = group.first? || return nil
      return nil unless head.step_type.string?
      test, negated, lua, any = TESTS[string(query, head.value_id)]? || return nil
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
      new(test, negated, any, target.value_id.to_i, other, values, regex)
    end

    private def self.string(query : Void*, id : UInt32) : String
      length = 0_u32
      pointer = LibTreeSitter.ts_query_string_value_for_id(query, id, pointerof(length))
      String.new(pointer, length)
    end
  end
end
