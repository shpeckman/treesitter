Crystal grammars
================

.. contents::
   :local:

Grammars in Crystal
-------------------

``languages/<name>/<name>.cr`` holds a grammar converted to Crystal, so no
shared library is needed, next to the ``grammar.js`` it was generated from and
its queries in ``custom/``:

.. list-table::
   :header-rows: 1
   :widths: 20 30 50

   * - Require
     - Language
     - Grammar repository
   * - ``treesitter/languages/crystal_doc``
     - ``TreeSitter::Grammars::CrystalDoc`` (``crystal_doc``, Crystal
       documentation comments)
     - shpeckman/tree-sitter-crystal-doc
   * - ``treesitter/languages/tree``
     - ``TreeSitter::Grammars::Tree`` (``tree``, directory-tree listings)
     - shpeckman/tree-sitter-tree

.. code-block:: crystal

   require "treesitter/languages/crystal_doc"

   parser = TreeSitter::Parser.new(TreeSitter::Grammars::CrystalDoc.language)
   tree = parser.parse("Returns the *name*.\n")
   tree.root.type # => "document"

``.language`` builds the grammar on first call and returns the same
``Language`` afterwards. Parse trees match those of the C grammar node for
node: the specs check crystal-doc against the expected trees of its corpus and
tree against its C parser.

The C sources stay in the grammar repositories. After a grammar changes there,
copy its ``grammar.js`` into ``languages/<name>/`` and its ``queries/`` files
into ``languages/<name>/custom/``, run ``tools/grammars.sh sync`` and
regenerate the Crystal version; for crystal-doc, also copy its ``test/corpus``
into ``spec/fixtures/crystal-doc/test/``:

.. code-block:: sh

   crystal run src/generate.cr -- --require ../../src/treesitter \
     path/to/tree-sitter-crystal-doc/src/parser.c languages/crystal_doc/crystal_doc.cr

Convert another grammar from its generated ``parser.c`` (ABI 14 or 15) with:

.. code-block:: sh

   crystal run src/generate.cr -- [--require PATH] [--module NAME] [--scanner PATH] path/to/parser.c output.cr

The output defines ``TreeSitter::Grammars::<Name>.language``; ``--module``
sets ``<Name>`` (default: the grammar name in CamelCase) and ``--require`` the
path the output requires for this shard (default ``treesitter``). A grammar
with an external scanner needs ``--scanner path/to/scanner.c`` (``.cc`` for
C++): the output links the scanner, compiling it with ``cc`` (``CC``, or
``c++``/``CXX``) next to the source when the program is built and again
whenever the source or a header beside it (or in ``tree_sitter/``) is newer,
so keep the source where it was given relative to the output. A compile error
fails the build with the compiler's message. The converter exits with an error
for an external scanner without ``--scanner`` or C it does not recognise.

Typed nodes
-----------

``crystal run src/node_types.cr -- [--require PATH] path/to/node-types.json
Module::Name output.cr`` writes a struct per named node type of a grammar's
``node-types.json``, wrapping a ``Node``: ``TYPE``, ``.from?(node)`` (``nil``
for another type), ``node``, a method per field (the type, ``nil`` when
optional, an ``Array`` when multiple; a required field missing raises
``Error``) and ``children`` for the named children outside fields. Supertypes
become union aliases, ``AnyNode`` is the union of all structs, node types
whose names give the same constant get a numeric suffix (``_expression`` and
``expression`` become ``Expression`` and ``Expression2``), and
``Module::Name.wrap(node)`` returns the struct for a node or the node itself
for anonymous and unknown types.

.. code-block:: crystal

   pair = Json::Pair.from?(node).not_nil!
   pair.key     # Json::String
   pair.value   # Json::Value (a supertype alias)
