// External scanner of the scanned spec grammar: a block is `<<` up to the next `>>`.
#include "tree_sitter/parser.h"

enum TokenType { BLOCK };

void *tree_sitter_scanned_external_scanner_create(void) { return NULL; }
void tree_sitter_scanned_external_scanner_destroy(void *payload) {}
unsigned tree_sitter_scanned_external_scanner_serialize(void *payload, char *buffer) { return 0; }
void tree_sitter_scanned_external_scanner_deserialize(void *payload, const char *buffer, unsigned length) {}

bool tree_sitter_scanned_external_scanner_scan(void *payload, TSLexer *lexer, const bool *valid_symbols) {
  if (!valid_symbols[BLOCK]) return false;
  while (lexer->lookahead == ' ' || lexer->lookahead == '\n' || lexer->lookahead == '\t') lexer->advance(lexer, true);
  if (lexer->lookahead != '<') return false;
  lexer->advance(lexer, false);
  if (lexer->lookahead != '<') return false;
  lexer->advance(lexer, false);
  for (;;) {
    if (lexer->eof(lexer)) return false;
    int32_t c = lexer->lookahead;
    lexer->advance(lexer, false);
    if (c == '>' && lexer->lookahead == '>') {
      lexer->advance(lexer, false);
      lexer->result_symbol = BLOCK;
      return true;
    }
  }
}
