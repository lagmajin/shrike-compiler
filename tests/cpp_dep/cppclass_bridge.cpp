#include "cppclass.h"
#include "cppclass_bridge.h"

#include <cstdlib>
#include <new>

extern "C" {

Widget* Widget_create(void) {
    void *mem = std::malloc(sizeof(demo::Widget));
    if (!mem) return nullptr;
    return reinterpret_cast<Widget*>(new (mem) demo::Widget());
}

void Widget_destroy(Widget* self) {
    if (!self) return;
    reinterpret_cast<demo::Widget*>(self)->~Widget();
    std::free(self);
}

int Widget_compute(Widget* self, int x) {
    return reinterpret_cast<demo::Widget*>(self)->compute(x);
}

int Widget_version(void) {
    return demo::Widget::version();
}

void Widget_set_value(Widget* self, int v) {
    reinterpret_cast<demo::Widget*>(self)->set_value(v);
}

int Widget_get_value(Widget* self) {
    return reinterpret_cast<demo::Widget*>(self)->get_value();
}

}
