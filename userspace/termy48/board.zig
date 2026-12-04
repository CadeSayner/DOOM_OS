const std = @import("std");

pub const Direction = enum {
    up,
    down,
    left,
    right,
};

pub const Board = struct {
    tiles: [16]u32 = .{0} ** 16,
    score: u32 = 0,
    random_state: u32 = 1,

    pub fn init(seed: u32) Board {
        var board = Board{ .random_state = if (seed == 0) 1 else seed };
        _ = board.addRandomTile();
        _ = board.addRandomTile();
        return board;
    }

    pub fn reset(self: *Board, seed: u32) void {
        self.* = Board.init(seed);
    }

    pub fn slide(self: *Board, direction: Direction) bool {
        const previous = self.tiles;

        for (0..4) |line| {
            var compacted: [4]u32 = .{0} ** 4;
            var compacted_len: usize = 0;
            for (0..4) |depth| {
                const value = self.tiles[cellIndex(direction, line, depth)];
                if (value != 0) {
                    compacted[compacted_len] = value;
                    compacted_len += 1;
                }
            }

            var merged: [4]u32 = .{0} ** 4;
            var source: usize = 0;
            var destination: usize = 0;
            while (source < compacted_len) {
                if (source + 1 < compacted_len and compacted[source] == compacted[source + 1]) {
                    const value = compacted[source] * 2;
                    merged[destination] = value;
                    self.score +%= value;
                    source += 2;
                } else {
                    merged[destination] = compacted[source];
                    source += 1;
                }
                destination += 1;
            }

            for (0..4) |depth| {
                self.tiles[cellIndex(direction, line, depth)] = merged[depth];
            }
        }

        if (std.mem.eql(u32, &previous, &self.tiles)) return false;
        _ = self.addRandomTile();
        return true;
    }

    pub fn isGameOver(self: *const Board) bool {
        for (self.tiles, 0..) |value, index| {
            if (value == 0) return false;
            if (index % 4 < 3 and value == self.tiles[index + 1]) return false;
            if (index < 12 and value == self.tiles[index + 4]) return false;
        }
        return true;
    }

    fn addRandomTile(self: *Board) bool {
        var empty_count: u32 = 0;
        for (self.tiles) |value| {
            if (value == 0) empty_count += 1;
        }
        if (empty_count == 0) return false;

        var target = self.nextRandom() % empty_count;
        for (&self.tiles) |*value| {
            if (value.* != 0) continue;
            if (target == 0) {
                value.* = if (self.nextRandom() % 10 == 0) 4 else 2;
                return true;
            }
            target -= 1;
        }
        return false;
    }

    fn nextRandom(self: *Board) u32 {
        var value = self.random_state;
        value ^= value << 13;
        value ^= value >> 17;
        value ^= value << 5;
        self.random_state = if (value == 0) 1 else value;
        return self.random_state;
    }
};

fn cellIndex(direction: Direction, line: usize, depth: usize) usize {
    return switch (direction) {
        .up => depth * 4 + line,
        .down => (3 - depth) * 4 + line,
        .left => line * 4 + depth,
        .right => line * 4 + 3 - depth,
    };
}

test "a move merges equal tiles once and updates the score" {
    var board = Board.init(1);
    board.tiles = .{ 2, 2, 2, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    board.score = 0;

    try std.testing.expect(board.slide(.left));
    try std.testing.expectEqual(@as(u32, 8), board.score);
    try std.testing.expectEqual(@as(u32, 4), board.tiles[0]);
    try std.testing.expectEqual(@as(u32, 4), board.tiles[1]);
    try std.testing.expectEqual(@as(u32, 0), board.tiles[2]);
    try std.testing.expectEqual(@as(u32, 0), board.tiles[3]);
}

test "a move that changes nothing does not add a tile" {
    var board = Board.init(1);
    board.tiles = .{ 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    const previous = board.tiles;

    try std.testing.expect(!board.slide(.left));
    try std.testing.expectEqualSlices(u32, &previous, &board.tiles);
}

test "full boards are game over only when no merges remain" {
    var board = Board.init(1);
    board.tiles = .{ 2, 4, 2, 4, 4, 2, 4, 2, 2, 4, 2, 4, 4, 2, 4, 2 };
    try std.testing.expect(board.isGameOver());

    board.tiles[15] = 4;
    try std.testing.expect(!board.isGameOver());
}
