#include "counter.hpp"

Counter::Counter(int start) : value_(start) {}

int Counter::add(int v) {
  value_ += v;
  return value_;
}

int Counter::value() const { return value_; }
