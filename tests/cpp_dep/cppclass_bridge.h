#ifndef CPPCLASS_BRIDGE_H
#define CPPCLASS_BRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct Widget Widget;

Widget* Widget_create(void);
void Widget_destroy(Widget* self);
int Widget_compute(Widget* self, int x);
int Widget_version(void);
void Widget_set_value(Widget* self, int v);
int Widget_get_value(Widget* self);

#ifdef __cplusplus
}
#endif

#endif
