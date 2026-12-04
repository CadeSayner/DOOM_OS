const std = @import("std");

const Operation = enum {
    add,
    subtract,
    multiply,
    divide,
};

pub const KeyAction = enum {
    ignored,
    changed,
    quit,
};

pub const Calculator = struct {
    display: [24]u8 = undefined,
    display_len: usize = 0,
    accumulator: f64 = 0,
    pending: ?Operation = null,
    replace_next: bool = false,
    error_state: bool = false,

    pub fn init() Calculator {
        var calculator: Calculator = .{};
        calculator.setDisplay("0");
        return calculator;
    }

    pub fn text(self: *const Calculator) []const u8 {
        return self.display[0..self.display_len];
    }

    pub fn operationText(self: *const Calculator) []const u8 {
        const operation = self.pending orelse return "";
        return switch (operation) {
            .add => "+",
            .subtract => "-",
            .multiply => "*",
            .divide => "/",
        };
    }

    pub fn press(self: *Calculator, key: u8) KeyAction {
        if (key >= '0' and key <= '9') {
            self.inputDigit(key);
            return .changed;
        }

        switch (key) {
            '.' => {
                if (self.error_state) {
                    self.clear();
                } else if (self.replace_next) {
                    self.resetEntry();
                    self.replace_next = false;
                }
                if (std.mem.indexOfScalar(u8, self.text(), '.') == null) {
                    self.append('.');
                }
                return .changed;
            },
            '+', '-', '*', '/' => {
                self.chooseOperation(key);
                return .changed;
            },
            '=', '\n' => {
                self.evaluate();
                return .changed;
            },
            'c', 'C' => {
                self.clear();
                return .changed;
            },
            '\x08' => {
                self.backspace();
                return .changed;
            },
            'q', 'Q', 27 => return .quit,
            else => return .ignored,
        }
    }

    fn inputDigit(self: *Calculator, digit: u8) void {
        if (self.error_state) {
            self.clear();
        } else if (self.replace_next) {
            self.resetEntry();
            self.replace_next = false;
        }

        if (std.mem.eql(u8, self.text(), "0")) {
            self.display[0] = digit;
            return;
        }

        if (self.display_len < self.display.len - 1) self.append(digit);
    }

    fn chooseOperation(self: *Calculator, key: u8) void {
        const operation = operationFromKey(key);
        if (self.error_state) self.clear();

        if (self.pending) |previous| {
            if (!self.replace_next) {
                const result = calculate(self.accumulator, self.parseDisplay(), previous) orelse {
                    self.showError();
                    return;
                };
                self.setValue(result);
                if (self.error_state) return;
            }
        } else {
            self.accumulator = self.parseDisplay();
        }

        self.pending = operation;
        self.replace_next = true;
    }

    fn evaluate(self: *Calculator) void {
        const operation = self.pending orelse return;
        const result = calculate(self.accumulator, self.parseDisplay(), operation) orelse {
            self.showError();
            return;
        };
        self.setValue(result);
        self.pending = null;
        self.replace_next = true;
    }

    fn clear(self: *Calculator) void {
        self.resetEntry();
        self.accumulator = 0;
        self.pending = null;
        self.replace_next = false;
        self.error_state = false;
    }

    fn resetEntry(self: *Calculator) void {
        self.setDisplay("0");
    }

    fn backspace(self: *Calculator) void {
        if (self.error_state or self.replace_next) {
            if (self.error_state) {
                self.clear();
            } else {
                self.resetEntry();
                self.replace_next = false;
            }
            return;
        }
        if (self.display_len <= 1) {
            self.setDisplay("0");
            return;
        }
        self.display_len -= 1;
        if (std.mem.eql(u8, self.text(), "-")) self.setDisplay("0");
    }

    fn parseDisplay(self: *const Calculator) f64 {
        var value: f64 = 0;
        var decimal_factor: f64 = 0.1;
        var after_decimal = false;
        var negative = false;
        for (self.text()) |char| {
            if (char == '-' and value == 0 and !after_decimal) {
                negative = true;
            } else if (char == '.') {
                after_decimal = true;
            } else if (char >= '0' and char <= '9') {
                const digit: f64 = @floatFromInt(char - '0');
                if (after_decimal) {
                    value += digit * decimal_factor;
                    decimal_factor *= 0.1;
                } else {
                    value = value * 10 + digit;
                }
            }
        }
        return if (negative) -value else value;
    }

    fn setValue(self: *Calculator, value: f64) void {
        if (!std.math.isFinite(value) or @abs(value) > 999_999_999_999) {
            self.showError();
            return;
        }

        const scaled: i64 = @intFromFloat(@round(value * 1000));
        const negative = scaled < 0;
        const magnitude: u64 = @intCast(if (negative) -scaled else scaled);
        const whole = magnitude / 1000;
        const fraction = magnitude % 1000;
        var cursor: usize = 0;
        if (negative) {
            self.display[cursor] = '-';
            cursor += 1;
        }

        const whole_text = std.fmt.bufPrint(self.display[cursor..], "{d}", .{whole}) catch unreachable;
        cursor += whole_text.len;
        if (fraction != 0) {
            self.display[cursor] = '.';
            cursor += 1;
            self.display[cursor] = @intCast('0' + fraction / 100);
            self.display[cursor + 1] = @intCast('0' + (fraction / 10) % 10);
            self.display[cursor + 2] = @intCast('0' + fraction % 10);
            cursor += 3;
            while (self.display[cursor - 1] == '0') cursor -= 1;
            if (self.display[cursor - 1] == '.') cursor -= 1;
        }
        self.display_len = cursor;
        self.error_state = false;
    }

    fn showError(self: *Calculator) void {
        self.setDisplay("ERROR");
        self.pending = null;
        self.replace_next = true;
        self.error_state = true;
    }

    fn append(self: *Calculator, char: u8) void {
        if (self.display_len >= self.display.len) return;
        self.display[self.display_len] = char;
        self.display_len += 1;
    }

    fn setDisplay(self: *Calculator, value: []const u8) void {
        @memcpy(self.display[0..value.len], value);
        self.display_len = value.len;
    }
};

fn operationFromKey(key: u8) Operation {
    return switch (key) {
        '+' => .add,
        '-' => .subtract,
        '*' => .multiply,
        '/' => .divide,
        else => unreachable,
    };
}

fn calculate(left: f64, right: f64, operation: Operation) ?f64 {
    const result = switch (operation) {
        .add => left + right,
        .subtract => left - right,
        .multiply => left * right,
        .divide => if (right == 0) return null else left / right,
    };
    return if (std.math.isFinite(result)) result else null;
}

test "calculator evaluates chained basic operations" {
    var calculator = Calculator.init();
    _ = calculator.press('1');
    _ = calculator.press('2');
    _ = calculator.press('+');
    _ = calculator.press('3');
    _ = calculator.press('=');
    try std.testing.expectEqualStrings("15", calculator.text());

    _ = calculator.press('*');
    _ = calculator.press('2');
    _ = calculator.press('=');
    try std.testing.expectEqualStrings("30", calculator.text());
}

test "calculator keeps decimal results concise" {
    var calculator = Calculator.init();
    _ = calculator.press('1');
    _ = calculator.press('.');
    _ = calculator.press('5');
    _ = calculator.press('*');
    _ = calculator.press('2');
    _ = calculator.press('=');
    try std.testing.expectEqualStrings("3", calculator.text());
}

test "division by zero is shown and can be cleared" {
    var calculator = Calculator.init();
    _ = calculator.press('8');
    _ = calculator.press('/');
    _ = calculator.press('0');
    _ = calculator.press('=');
    try std.testing.expectEqualStrings("ERROR", calculator.text());

    _ = calculator.press('c');
    try std.testing.expectEqualStrings("0", calculator.text());
}
