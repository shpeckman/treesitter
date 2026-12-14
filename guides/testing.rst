Testing
=======

.. contents::
   :local:

Query tests
-----------

``Assertion.parse(tree, text)`` reads expectations from the comments of a test
file (nodes whose type contains ``comment``), as in Tree-sitter's highlight
and tags tests: ``<-`` asserts at the comment's column, a run of ``^`` under
each caret, both on the nearest line above that is not an assertion, and
``!name`` asserts the capture is absent. ``Assertion.check(assertions, query,
tree, text)`` returns the failures as ``"row:column: expected name"`` or
``"row:column: unexpected name"``.

.. code-block:: js

   var x = 1;
   // <- keyword
   //  ^ variable

Spec fixture
------------

``require "treesitter/fixture"`` (not loaded by ``require "treesitter"``) adds
``TreeSitter::Fixture``. It compiles the C grammars in ``spec/fixtures`` with
``cc`` into a temporary directory on first use:

.. code-block:: crystal

   json = TreeSitter::Fixture.language("json")
   tree = TreeSitter::Fixture.language("tree")
   scanned = TreeSitter::Fixture.language("scanned")
   TreeSitter::Fixture.library("tree")   # path of the compiled .so
   TreeSitter::Fixture.clean             # removes the compiled libraries

The JSON grammar (``spec/fixtures/json``, MIT) comes from tree-sitter-json.
The ``scanned`` grammar (``spec/fixtures/scanned``) has an external scanner:
words, and blocks from ``<<`` to the next ``>>``. The directory-tree grammar
(``spec/fixtures/tree``) is the ABI-14 parser of shpeckman/tree-sitter-tree
with its highlight queries, corpus tests and a full example. After that
grammar changes, copy its ``src/parser.c``, ``queries``, ``test`` and
``examples`` into ``spec/fixtures/tree/`` and regenerate
``languages/tree/tree.cr``:

.. code-block:: sh

   crystal run src/generate.cr -- --require ../../src/treesitter spec/fixtures/tree/parser.c languages/tree/tree.cr
