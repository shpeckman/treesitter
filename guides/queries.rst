Queries
=======

.. contents::
   :local:

Query files
-----------

``Queries.read(language, kind)`` returns the installed ``kind`` query
(``"highlights"``, ``"injections"``, ``"locals"``, ``"folds"``, …) of a
language, or ``nil``. It searches ``Queries.directories`` for
``<directory>/<language>/<kind>.scm``, the layout of Neovim and Helix runtime
directories; the default is ``$XDG_DATA_HOME/tree-sitter/queries`` (else
``~/.local/share/tree-sitter/queries``), where the grammar registry installs
queries. ``Queries.paths(language, kind)`` lists the files found. Both take an
optional third argument, the directories to search in place of
``Queries.directories``. An unreadable file raises ``Error``.

.. code-block:: crystal

   TreeSitter::Queries.directories << "/usr/share/nvim/runtime/queries"
   highlights = TreeSitter::Queries.read("lua", "highlights")

The first directory holding a file wins. Leading comment lines combine files,
as in Neovim:

- ``; inherits: c,cpp`` puts the same kind of query of those languages first,
  recursively; each language is read once. ``; inherits: (c)`` inherits ``c``
  only when the file is read for its own language, not when another language
  inherits it.
- ``; extends`` appends the file to the one found in an earlier directory
  instead of replacing it.

``HighlightConfiguration.load(name, highlight_names)`` loads the grammar with
``Language.load(name)`` and its installed highlights, injections and locals,
configured with the names; it raises ``Error`` when the grammar or its
highlights query is missing.

Queries
-------

.. code-block:: crystal

   query = TreeSitter::Query.new(json, <<-SCM)
     (pair key: (string) @key)
     ((string (string_content) @keyword) (#any-of? @keyword "if" "else"))
     SCM

   query.each_capture(root, text) do |capture|
     capture.name             # "key"
     capture.node.range       # bytes
     capture.pattern          # index of the pattern that matched
   end

   query.each_match(root, text, 0...40) do |match|
     match["key"]             # first node captured as key
     match.nodes("key")       # every one, for quantified captures
   end

``each_capture`` yields captures in text order, which is what highlighting
needs. ``each_match`` yields whole matches. Both take an optional range of
bytes or of ``Point``\ s (``Point.new(4, 0)...Point.new(9, 0)`` for rows 4 to
8). ``match_limit = n`` caps the matches a run keeps in progress (``nil``, the
default, uses the library's limit; below 1 raises ``ArgumentError``); after a
run, ``exceeded_match_limit?`` tells whether it dropped matches, so a
highlighter can bound pathological queries. The text for predicates comes from
a ``TreeSitter::Source`` (``text(from, to)``); passing a ``String`` wraps it
in a ``StringSource``. Text held elsewhere, such as a line buffer, includes
``Source`` so a query never builds the whole document.

``containing:`` (bytes or ``Point``\ s, like the range) keeps only matches
whose captured nodes all lie inside it, while the range keeps those that
intersect it. ``max_start_depth = n`` keeps only matches whose root is at most
*n* levels below the queried node (``0``: the node itself). ``timeout =
10.milliseconds`` stops a run early; ``timed_out?`` tells whether the last run
did.

.. list-table::
   :header-rows: 1
   :widths: 35 65

   * - Method
     - Returns
   * - ``pattern_range(i)``
     - The bytes of pattern *i* in the query source
   * - ``rooted?(i)``, ``non_local?(i)``
     - Whether the pattern has one root node, or matches across siblings
   * - ``guaranteed_at?(byte)``
     - Whether a match is certain once the pattern step at *byte* is reached
   * - ``quantifier(i, name)``
     - How often capture *name* occurs in pattern *i*: ``Query::Quantifier``
       ``Zero``, ``ZeroOrOne``, ``ZeroOrMore``, ``One``, ``OneOrMore``
   * - ``disable_capture(name)``, ``disable_pattern(i)``
     - Removes a capture or a pattern from the query for good
   * - ``property_predicates(i)``
     - The ``#is?``/``#is-not?`` tests of the pattern as
       ``Query::PropertyPredicate`` (``key``, ``value``, ``capture``,
       ``positive``)
   * - ``directives(i)``
     - Directives other than ``#set!`` (``#strip!``, ``#select-adjacent!``, …)
       as ``Query::Directive`` (``name``, ``captures``, ``values``)

A query the grammar rejects raises ``QueryError``, which carries its ``kind``
(``Syntax``, ``NodeType``, ``Field``, ``Capture``, ``Structure``,
``Language``) and byte ``offset``. ``HighlightConfiguration`` and
``TagsConfiguration`` report the offset in the query text that holds the
error.

Predicates
----------

.. list-table::
   :header-rows: 1
   :widths: 35 65

   * - Predicate
     - Passes when the capture's text
   * - ``#eq? @a "x"``, ``#eq? @a @b``
     - Equals the string, or the other capture's text
   * - ``#match? @a "re"`` (also ``#vim-match?``)
     - Matches the regular expression (PCRE)
   * - ``#lua-match? @a "%u%w*"``
     - Matches the Lua pattern, translated to a regular expression
   * - ``#any-of? @a "x" "y"``
     - Is one of the strings

Helix's node predicates test the captured nodes instead of their text:

.. list-table::
   :header-rows: 1
   :widths: 35 65

   * - Predicate
     - Passes when
   * - ``#kind-eq? @a "type"``
     - The node's type is the string
   * - ``#same-line? @a @b``
     - Both nodes start on the same row
   * - ``#one-line? @a``
     - The node starts and ends on the same row

Neovim's node predicates:

.. list-table::
   :header-rows: 1
   :widths: 35 65

   * - Predicate
     - Passes when
   * - ``#has-ancestor? @a "t1" "t2"``
     - An ancestor of the node has one of the types
   * - ``#has-parent? @a "t1" "t2"``
     - The node's parent has one of the types
   * - ``#contains? @a "x" "y"``
     - The node's text contains one of the strings

``#is?`` and ``#is-not?`` filter only in ``Highlighter`` (``(#is? local)``);
``Query`` returns them through ``property_predicates``.

``query.predicate(name) { |nodes, arguments, source| … }`` evaluates predicate
*name* with the block in later runs, in place of a built-in predicate of that
name or of skipping an unknown one; ``"is?"`` makes ``Query`` filter ``#is?``.
The block gets the nodes of the predicate's first capture in the match (empty
when it names none), its string arguments and the ``Source``, and returns
whether the match passes:

.. code-block:: crystal

   query.predicate("starts-with?") do |nodes, arguments, source|
     nodes.all? { |node| source.text(node.start_byte, node.end_byte).starts_with?(arguments[0]) }
   end

Each predicate has a ``not-`` form (``#not-eq?``, …). A quantified capture
(``(string)+ @a``) passes when every one of its nodes passes; the ``any-``
forms of the text predicates (``#any-eq?``, ``#any-not-eq?``, ``#any-match?``,
``#any-lua-match?``, …) pass when one node does. A capture missing from the
match passes. Directives (``#set!``, ``#make-range!``), unknown predicates not
registered with ``predicate`` and a ``#match?`` whose expression does not
compile are skipped, so the match is reported as if they were absent.

``query.properties(pattern)`` holds the ``#set!`` directives of a pattern as
key → value (``""`` when a key is set without one): ``(#set!
injection.language "lua")`` gives ``{"injection.language" => "lua"}``. Read it
with ``match.pattern`` or ``capture.pattern``. ``query.properties(pattern,
capture)`` holds those that apply to one capture: the pattern's, overridden by
those set for the capture (``(#set! @link url "x")``). A capture as value is
kept as ``"@name"``.
