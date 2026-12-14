// External scanner of the gitignore grammar: line ends and trailing spaces.
//
// A line end followed by another line of the same section is `_newline`; line
// ends followed by blank lines (empty or spaces only), or by the end of the
// file, are one `_blank` token. Spaces before a line end or the end of the
// file are `trailing_space`; elsewhere they belong to the pattern.

#include "tree_sitter/parser.h"

enum TokenType { NEWLINE, BLANK, TRAILING_SPACE };

void *tree_sitter_gitignore_external_scanner_create(void) { return NULL; }

void tree_sitter_gitignore_external_scanner_destroy(void *payload) { (void)payload; }

unsigned tree_sitter_gitignore_external_scanner_serialize(void *payload, char *buffer) {
  (void)payload;
  (void)buffer;
  return 0;
}

void tree_sitter_gitignore_external_scanner_deserialize(void *payload, const char *buffer, unsigned length) {
  (void)payload;
  (void)buffer;
  (void)length;
}

// Consumes a line end ("\n" or "\r\n") at the lookahead; returns false when there is none.
static bool line_end(TSLexer *lexer) {
  if (lexer->lookahead == '\r') {
    lexer->advance(lexer, false);
    if (lexer->lookahead != '\n') return false;
  }
  if (lexer->lookahead != '\n') return false;
  lexer->advance(lexer, false);
  return true;
}

bool tree_sitter_gitignore_external_scanner_scan(void *payload, TSLexer *lexer, const bool *valid_symbols) {
  (void)payload;
  bool newline = valid_symbols[NEWLINE], blank = valid_symbols[BLANK];
  if (!newline && !blank && !valid_symbols[TRAILING_SPACE]) return false;

  bool spaces = false;
  while (lexer->lookahead == ' ') {
    lexer->advance(lexer, false);
    spaces = true;
  }
  if (spaces) {
    bool at_end = lexer->eof(lexer) || lexer->lookahead == '\n' || lexer->lookahead == '\r';
    if (!at_end) return false;
    if (valid_symbols[TRAILING_SPACE]) {
      lexer->mark_end(lexer);
      lexer->result_symbol = TRAILING_SPACE;
      return true;
    }
  }

  // A blank line at the start of the file, or line ends after a line.
  if (lexer->eof(lexer)) {
    if (!spaces || !blank) return false;
    lexer->mark_end(lexer);
    lexer->result_symbol = BLANK;
    return true;
  }
  if (!line_end(lexer)) return false;
  lexer->mark_end(lexer);

  unsigned lines = spaces ? 2 : 1;
  for (;;) {
    while (lexer->lookahead == ' ') lexer->advance(lexer, false);
    if (lexer->eof(lexer)) {
      lexer->mark_end(lexer);
      lines++;
      break;
    }
    if (lexer->lookahead != '\n' && lexer->lookahead != '\r') break;
    if (!line_end(lexer)) break;
    lexer->mark_end(lexer);
    lines++;
  }

  if (lines == 1 && newline) {
    lexer->result_symbol = NEWLINE;
  } else if (blank) {
    lexer->result_symbol = BLANK;
  } else {
    lexer->result_symbol = NEWLINE;
  }
  return true;
}
