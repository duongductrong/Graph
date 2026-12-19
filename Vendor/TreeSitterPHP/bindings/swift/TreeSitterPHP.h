#pragma once
#ifdef __cplusplus
extern "C" {
#endif
typedef struct TSLanguage TSLanguage;
const TSLanguage *tree_sitter_php(void);
const TSLanguage *tree_sitter_php_only(void);
#ifdef __cplusplus
}
#endif
