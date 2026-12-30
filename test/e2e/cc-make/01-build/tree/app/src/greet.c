#include <stdio.h>
#include "greet.h"

static const char *words[] = {
#include "../../data/table.inc"
};

void greet(void) { puts(words[0]); }
