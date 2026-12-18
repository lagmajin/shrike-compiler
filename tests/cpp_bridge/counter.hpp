#pragma once

class Counter {
 public:
  explicit Counter(int start);
  int add(int v);
  int value() const;

 private:
  int value_;
};
