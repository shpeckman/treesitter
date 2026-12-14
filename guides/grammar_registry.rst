Grammar registry
================

``tools/grammars.yml`` lists every grammar with the source it is built from
and where its queries come from. The queries of all entries are kept in the
shard, in ``languages/<name>/queries/``, next to the hand-kept ``custom/``
files and any grammar the shard keeps for that language.
``tools/grammars.sh`` builds the grammars into
``~/.local/lib/libtree-sitter-<name>.so``, where ``Language.load(name)`` finds
them, and copies their queries from ``languages/<name>/queries/`` into
``${XDG_DATA_HOME:-~/.local/share}/tree-sitter/queries/<name>/``:

.. code-block:: sh

   tools/grammars.sh install                 # every grammar in the registry
   tools/grammars.sh install rust tsx        # these, plus the entries they require
   tools/grammars.sh install ~/src/tree-sitter-tree   # the grammar checked out in this directory
   tools/grammars.sh --force install json    # rebuild even when current
   tools/grammars.sh list                    # registry revision, installed revision, status
   tools/grammars.sh fetch                   # download every source into the cache, build nothing
   tools/grammars.sh sync                    # regenerate queries/ from the registry's sources

An ``install`` argument containing a ``/`` is a grammar directory rather than
a registry entry: a checkout with a ``tree-sitter.json``. Each grammar listed
there (at its ``path``, default the directory itself) is built as it is on
disk, uncommitted changes included, and its ``queries/`` directory is
installed. Such builds always run, even without ``--force``, and leave no
revision record, so ``list`` shows a registry entry of that name as missing
until the registry version is installed again.

Options: ``-j N`` builds N grammars in parallel (default: the number of CPUs,
at most one per 3 GiB of available memory, because compiling a large grammar
takes up to 3 GiB), ``-r FILE`` reads another registry. A grammar is current
when its installed library and queries were built from the revisions the
registry names now; ``install`` skips current grammars. Each library replaces
the old one by rename, so running programs keep the copy they loaded. A failed
grammar leaves its installed files alone; the command lists failures with the
end of their build log and exits nonzero.

A grammar is ``modified`` when its installed queries were edited after
installation; ``install`` keeps them until ``--force`` is given.

``sync`` rebuilds every ``languages/<name>/queries/`` from scratch: the shared query source
(nvim-treesitter), each entry's own ``queries`` directory, each grammar's
``tags.scm`` (from ``<location>/queries/`` or ``queries/`` of its repository)
when the other sources have none, the hand-kept files in
``languages/<name>/custom/`` at the shard's root, which replace or add single
files, and
finally the shared tags source (Helix) for languages that still have no
``tags.scm``. A shared ``tags.scm`` is skipped when the language is in
``tags.exclude``, when it inherits from a language without one or when the
entry is a local grammar. The ``queries/`` directories are only replaced when
every entry was gathered; a language directory left empty is removed. Run it after changing a
revision in the registry, and commit the result.

``fetch`` and ``install`` keep every repository they download in
``${XDG_CACHE_HOME:-~/.cache}/treesitter/git``, with each registry revision
pinned, so later builds of those revisions work offline.

Requires Linux, bash 4.3+, git, ``cc``/``c++``, ``nm``, ``flock``, ``sha1sum``
and `mikefarah/yq <https://github.com/mikefarah/yq>`__ v4; entries with
``generate: true`` also need ``npx`` and ``npm`` (Node.js); ``tree-sitter-*``
packages that a ``grammar.js`` requires are installed at their
``package.json`` versions, without install scripts, before generating.
Grammars are compiled with ccache disabled, since it would preprocess very
large ``parser.c`` files into temporary files many times their size. Installed
revisions are recorded in
``${XDG_STATE_HOME:-~/.local/state}/treesitter/<name>``. Git credentials
apply, so private repositories work.

The registry format:

.. code-block:: yaml

   cli: 0.25.10      # tree-sitter-cli version that generates parsers for `generate: true` entries
   abi: 15           # ABI those parsers are generated for
   queries:          # shared query source: <path>/<name> holds the queries of entry <name>
     url: https://github.com/nvim-treesitter/nvim-treesitter
     revision: d3b72927d068ca6d30a7e2abf2eea660a14414a9
     path: runtime/queries
   tags:             # shared tags source: <path>/<name>/tags.scm, dashes and dots read as underscores
     url: https://github.com/helix-editor/helix
     revision: ffcec2edeb996a0169ca50e5d3e707cf1a1fb4b4
     path: runtime/queries
     exclude: [erlang, just, svelte]   # languages whose shared tags.scm the grammar rejects
   grammars:
     tsx:
       url: https://github.com/tree-sitter/tree-sitter-typescript   # git repository
       revision: 75b3874edb2dc714fb1fd77a32013d0f8699989f           # commit or tag
       location: tsx                   # directory holding src/, when not the repository root
       requires: [ecma, jsx, typescript]   # entries installed along with this one
     tree:
       url: https://github.com/shpeckman/tree-sitter-tree
       revision: 2a19c620d8466ff0d84b076b0eefbbc44f13fca3
       queries: queries                # take queries from this directory of the grammar's repository
     teal:
       url: https://github.com/euclidianAce/tree-sitter-teal
       revision: ac6b42ffb23d5d52b582c02508dd3524ac0ba3df
       generate: true                  # src/parser.c is not committed; generate it first
     gitignore:
       local: true                     # kept in languages/gitignore/
     ecma: {}                          # queries only: other entries inherit from them

The entry name is the grammar's name: the library defines
``tree_sitter_<name>``. Each library is built from ``src/parser.c`` and
``src/scanner.c`` or ``src/scanner.cc``. ``install`` copies
``languages/<name>/queries/`` when it exists and otherwise keeps whatever queries are
installed.

An entry with ``local: true`` has no ``url``: its grammar is kept in the
shard, in ``languages/<name>/`` at the shard's root, with ``grammar.js``,
the generated ``src/`` (committed, so installing needs only a C compiler), its
queries in ``custom/`` and ``test/corpus/``. ``install`` builds a copy of
that directory (regenerated from ``grammar.js`` first with
``generate: true``); its revision in the state file and in ``list`` (shown as
``local:<digest>``) is a digest of ``grammar.js`` and ``src/``, so editing
them makes the grammar outdated. ``sync`` takes a local grammar's queries
only from its ``custom/`` directory, not from the shared sources, whose queries target other node types. After
editing ``grammar.js``, regenerate and test it in its directory with
``npx tree-sitter-cli@<cli> generate --abi <abi>`` and ``... test``, then run
``sync`` and ``install``.

Queries from nvim-treesitter contain nvim-specific predicates
(``#lua-match?``, ``#set!``) and ``; inherits:`` lines.
