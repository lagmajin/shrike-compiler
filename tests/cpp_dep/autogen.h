#ifndef AUTOGEN_H
#define AUTOGEN_H

class AutoBox {
public:
    AutoBox() : value_(0) {}
    int get() const { return value_; }
    void set(int v) { value_ = v; }
    int add(int x) const { return value_ + x; }
private:
    int value_;
};

#endif
