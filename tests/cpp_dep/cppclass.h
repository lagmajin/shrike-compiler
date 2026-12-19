#ifndef CPPCLASS_H
#define CPPCLASS_H

namespace demo {

class Widget {
public:
    Widget();
    ~Widget();
    int compute(int x) const;
    static int version();
    void set_value(int v);
    int get_value() const;

private:
    int value_;
};

} // namespace demo

#endif
