#include "cppclass.h"

namespace demo {

Widget::Widget() : value_(0) {}

Widget::~Widget() {}

int Widget::compute(int x) const { return value_ + x; }

int Widget::version() { return 42; }

void Widget::set_value(int v) { value_ = v; }

int Widget::get_value() const { return value_; }

}
