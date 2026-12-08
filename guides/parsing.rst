Parsing
=======

.. contents::
   :local:

Languages
---------

``Language.load(name)`` finds and loads a grammar from
``Language.directories``. Lookup checks each directory in order for
``libtree-sitter-<name>.so`` and ``<name>.so``; ``Language.find(name)``
returns the matching path or ``nil``. The default directories are
``~/.local/lib``, ``/usr/local/lib``, ``/usr/local/lib64``, ``/usr/lib``, and
``/usr/lib64``. Replace, append to, or prepend to the array to configure
lookup:

.. code-block:: crystal

   TreeSitter::Language.directories.unshift("/opt/tree-sitter")
   json = TreeSitter::Language.load("json")

``Language.load(name)`` raises ``TreeSitter::Error`` when no library is found.
``Language.load(path, name, symbol = "tree_sitter_<name>")`` opens an explicit
grammar library and calls its entry function; dashes in the name become
underscores in the default symbol. Both forms raise ``TreeSitter::Error`` when
the library or symbol is missing, or when the grammar's ABI is outside
``Language::MIN_ABI..Language::MAX_ABI`` (13 to 15). A grammar linked into the
program can be wrapped directly: ``Language.new(tree_sitter_json(), "json")``.
Loaded libraries stay open for the life of the process.

Parsing
-------

.. list-table::
   :header-rows: 1
   :widths: 35 65

   * - Call
     - Parses
   * - ``parse(text, old_tree = nil)``
     - A string
   * - ``parse(old_tree = nil) { |byte, point| bytes }``
     - Text read in chunks: the block gets a byte offset and its ``Point`` and
       returns the bytes from there, of any length, and an empty slice at the
       end. Text kept as lines can answer by ``point.row`` and
       ``point.column``
   * - ``parse(old_tree, cancel: ->(byte : Int32) { … }) { |byte, point| bytes
       }``
     - Chunks as above, asking ``cancel`` with the byte reached as it goes;
       returns ``nil`` once it answers ``true`` (a time budget, a newer edit),
       and the next parse starts over
   * - ``parse(text, old_tree = nil, timeout: 50.milliseconds)``
     - A string within a time budget; returns ``nil`` once it runs out, so a
       grammar whose error recovery explodes on some input cannot take
       unbounded time or memory
   * - ``parse(bytes, old_tree = nil, encoding: :utf16_le)``
     - Bytes in ``Parser::Encoding`` ``UTF8``, ``UTF16LE`` or ``UTF16BE``;
       offsets are then bytes of that encoding
   * - ``parse(old_tree = nil, encoding: …) { |byte, point| bytes }``
     - Chunks in that encoding
   * - ``parse(old_tree = nil, decoder: ->(bytes : Bytes) { {code_point, size}
       })``
     - Chunks in another encoding: the decoder returns the code point at the
       start of *bytes* and its length in bytes (``{0, 0}`` at the end)

A chunk must stay unchanged until the next call; the parser keeps the last one
alive. Raises ``Error`` when the parse does not finish.

To reparse after a change, describe it with ``Tree#edit`` and pass the old
tree:

.. code-block:: crystal

   tree = parser.parse("[1, 2]")
   tree.edit(TreeSitter::Edit.new(start_byte: 5, old_end_byte: 5, new_end_byte: 8,
     start_point: TreeSitter::Point.new(0, 5), old_end_point: TreeSitter::Point.new(0, 5),
     new_end_point: TreeSitter::Point.new(0, 8)))
   tree = parser.parse("[1, 2, 3]", tree)

``new_tree.changed_regions(old_tree)`` lists the ``Region``\ s (bytes and
points) whose syntax differs between the edited old tree and the new one; text
edited inside an unchanged structure is not among them.

``parser.included_regions = regions`` limits the following parses to those
regions of the text, in order and not overlapping, for a language embedded in
another one (a ``<script>`` in HTML, a fenced block in Markdown); an empty
array parses the whole text again. ``Node#region`` gives a node's region.

.. code-block:: crystal

   parser.included_regions = [script.region]
   inner = parser.parse(text)

``parser.included_regions`` reads them back, and ``tree.included_regions``
gives those a tree was parsed with (the whole text is one region ending at
``Int32::MAX``).

Offsets are bytes into UTF-8 text. A ``Point`` is a zero-based row and a byte
column; points compare by row, then column. ``Tree#copy`` makes an independent
copy, cheap to make, for use on another fiber.

For debugging, ``parser.logger = ->(type : TreeSitter::Parser::LogType,
message : String) { … }`` receives the parser's and lexer's log messages
(``nil`` stops them), ``parser.print_dot_graphs(file)`` writes a Graphviz
graph of each parse step to an open file (``nil`` stops), and
``tree.print_dot_graph(file)`` writes the tree. ``parser.reset`` drops the
state of a stopped parse. ``Tree#language`` is the grammar the tree was parsed
with, and ``tree.root(byte, point)`` returns the root as if the text started
at that offset.

Nodes
-----

``Node`` is a value tied to its ``Tree``, and it keeps the tree alive. Every
navigation method returns ``nil`` where there is no node.

.. list-table::
   :header-rows: 1
   :widths: 35 65

   * - Group
     - Methods
   * - Identity
     - ``type``, ``named?``, ``extra?``, ``==``
   * - Position
     - ``start_byte``, ``end_byte``, ``range``, ``start_point``, ``end_point``
   * - Errors
     - ``error?`` (an ``ERROR`` node), ``missing?`` (inserted by recovery,
       zero width), ``has_error?`` (either one inside), ``error_bytes`` (bytes
       in ``ERROR`` nodes plus one per missing node)
   * - Tree
     - ``parent``, ``child(i)``, ``child_count``, ``named_child(i)``,
       ``named_child_count``, ``field(name)``, ``field_name_for_child(i)``
       (``nil`` outside a field), ``first_named_child_for_byte(byte)`` (the
       first named child containing *byte* or after it)
   * - Siblings
     - ``next_sibling``, ``previous_sibling``, ``next_named_sibling``,
       ``previous_named_sibling``
   * - Search
     - ``descendant(from, to)``, ``named_descendant(from, to)``: the smallest
       node spanning a byte range, or a ``Point`` range when given two points
   * - Walk
     - ``each_child``, ``each_named_child``, ``each_descendant``: the node and
       everything below it, each before its children
   * - Fields
     - ``field(id)`` and ``field(name)``, ``fields(name)`` (every child in the
       field), ``field_name_for_named_child(i)``
   * - Grammar
     - ``symbol``, ``grammar_type``, ``grammar_symbol`` (before aliasing),
       ``language``, ``parse_state``, ``next_parse_state``,
       ``descendant_count``, ``child_with_descendant(node)``,
       ``first_child_for_byte(byte)``, ``has_changes?`` (edited since parsed)

``node.to_s`` is the node's S-expression, ``(document (array (number)))``,
with field names. After ``Tree#edit``, nodes kept from the old tree hold old
positions; ``node.edit(edit)`` returns the node with the same change applied.

``node.walk`` (or ``tree.walk``) returns a ``TreeCursor``, the fastest way to
visit many nodes. Its ``goto_first_child``, ``goto_last_child``,
``goto_next_sibling``, ``goto_previous_sibling`` and ``goto_parent`` return
whether they moved; ``goto_first_child_for(byte)`` or ``(point)`` moves to the
first child containing or after the position and returns its index (``nil`` if
none); ``goto_descendant(index)`` moves to a descendant by its preorder index.
``node``, ``field_name``, ``field_id``, ``depth`` and ``descendant_index``
describe the current position; ``reset(node)`` and ``reset(other_cursor)``
move it, and ``dup`` copies it with its position and starting node. A cursor
never leaves the node it started on.

.. code-block:: crystal

   cursor = tree.walk
   cursor.goto_first_child
   while cursor.goto_next_sibling
     puts "#{cursor.field_name}: #{cursor.node.type}"
   end

Language tables
---------------

.. list-table::
   :header-rows: 1
   :widths: 35 65

   * - Method
     - Returns
   * - ``symbol_count``, ``state_count``, ``field_count``
     - Table sizes
   * - ``symbol_name(id)``, ``symbol_type(id)``
     - A symbol's name and ``Language::SymbolType`` (``Regular``,
       ``Anonymous``, ``Supertype``, ``Auxiliary``), ``nil`` for an unknown
       id; ``Language::ERROR_SYMBOL`` (the symbol of ``ERROR`` nodes) is named
       ``"ERROR"``
   * - ``symbol(name, named = true)``
     - The id of a node type, ``nil`` if unknown; ``"ERROR"`` gives
       ``Language::ERROR_SYMBOL``
   * - ``field_id(name)``, ``field_name(id)``
     - Field ids (from 1) and names
   * - ``supertypes``, ``subtypes(id)``
     - Supertype symbols and the symbols each one stands for (empty for any
       other id)
   * - ``next_state(state, symbol)``
     - The parse state after *symbol*, 0 for none or an unknown state or
       symbol
   * - ``valid_symbols(state)``
     - Symbols that may come next, for completion or error messages:
       ``language.valid_symbols(node.next_parse_state)``
   * - ``version``
     - The grammar's ``SemanticVersion`` (ABI 15), ``nil`` when not given

Memory allocation
-----------------

``TreeSitter.allocator = TreeSitter::Allocator.new(malloc:, calloc:, realloc:,
free:)`` makes the runtime allocate parsers, trees, queries and cursors with
those functions, to count or limit memory; ``nil`` restores the C library's.
Set it first thing in the program: once a ``Parser``, ``Query``,
``TreeCursor`` or ``Language#valid_symbols`` has allocated, setting it raises
``Error``, as memory must be freed by the allocator that allocated it. Each
proc is called from C: it must not be a closure (``ArgumentError``), raise, or
return a null pointer.

.. code-block:: crystal

   module Usage
     class_property calls = 0
   end

   TreeSitter.allocator = TreeSitter::Allocator.new(
     malloc: ->(size : LibC::SizeT) { Usage.calls += 1; LibC.malloc(size) },
     calloc: ->(count : LibC::SizeT, size : LibC::SizeT) {
       LibC.malloc(count * size).tap(&.as(UInt8*).clear(count * size))
     },
     realloc: ->(pointer : Void*, size : LibC::SizeT) { LibC.realloc(pointer, size) },
     free: ->(pointer : Void*) { LibC.free(pointer) })
