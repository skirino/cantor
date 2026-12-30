#include <stdio.h>
#include "greet.h"
#include "version.h"

int main(void) {
  greet();
  printf("version %s %d %s\n", VERSION, twice(21), __FILE__);
  return 0;
}
