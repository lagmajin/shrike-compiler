#include <stdio.h>

int add(int a, int b) { return a + b; }

int main(void) {
    int x = 10;
    int y = add(x, 32);
    printf("%d\n", y);
    int i = 0;
    while (i < 3) {
        printf("%d\n", i);
        i = i + 1;
    }
    if (y == 42) {
        printf("%d\n", 1);
    } else {
        printf("%d\n", 0);
    }
    return 0;
}
