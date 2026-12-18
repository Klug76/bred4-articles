/* bred4 article fixture: C syntax */
#include <stdint.h>
#include <stddef.h>

typedef struct Ring {
    uint8_t *data;
    size_t   head;
    size_t   size;
} Ring;

static int ring_push(Ring *r, uint8_t value)
{
    if (r->size == 0 || !r->data) return -1;
    r->data[r->head] = value;
    r->head = (r->head + 1) % r->size;
    return 0;
}

static int ring_sum(const Ring *r)
{
    int sum = 0;
    for (size_t i = 0; i < r->size; i++) {
        switch (r->data[i]) {
        case 0:      break;
        case 1:      sum += 2; break;
        default:     sum += r->data[i]; break;
        }
    }
    return sum;
}

int main(void)
{
    uint8_t buf[16] = { 0 };
    Ring ring = { buf, 0, sizeof buf };
    for (int i = 0; i < 42; i++) ring_push(&ring, (uint8_t)i);
    return ring_sum(&ring) == 0;
}
