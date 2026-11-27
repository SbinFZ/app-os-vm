// SPDX-License-Identifier: MIT
// VT100 / xterm-256color Terminal Screen Buffer for Debian Terminal Windows

#import "UKVT100Screen.h"

typedef struct {
    uint32_t ch;
    uint32_t fg; // 0xRRGGBB
    uint32_t bg; // 0xRRGGBB
    uint8_t bold;
    uint8_t inverse;
    uint8_t underline;
} uk_cell_t;

#define DEFAULT_FG 0xECEFF4
#define DEFAULT_BG 0x0C0E14
#define MAX_SCROLLBACK 600

static const uint32_t kAnsi16Palette[16] = {
    0x1E222A, 0xE06C75, 0x98C379, 0xE5C07B,
    0x61AFEF, 0xC678DD, 0x56B6C2, 0xABB2BF,
    0x5C6370, 0xFF7A85, 0xA9DC76, 0xFFD866,
    0x78DCE8, 0xD484FF, 0x78E8D8, 0xFFFFFF
};

static uint32_t color256ToRGB(int idx) {
    if (idx < 0) return DEFAULT_FG;
    if (idx < 16) return kAnsi16Palette[idx];
    if (idx < 232) {
        int c = idx - 16;
        int r = (c / 36) % 6;
        int g = (c / 6) % 6;
        int b = c % 6;
        uint32_t rv = r ? (55 + r * 40) : 0;
        uint32_t gv = g ? (55 + g * 40) : 0;
        uint32_t bv = b ? (55 + b * 40) : 0;
        return (rv << 16) | (gv << 8) | bv;
    }
    if (idx < 256) {
        uint32_t v = 8 + (idx - 232) * 10;
        return (v << 16) | (v << 8) | v;
    }
    return DEFAULT_FG;
}

static UIColor *colorFromRGB(uint32_t rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1.0];
}

@interface UKVT100Screen () {
    uk_cell_t *_grid;
    uk_cell_t *_altGrid;
    BOOL _useAltScreen;

    NSInteger _rows;
    NSInteger _cols;
    NSInteger _curRow;
    NSInteger _curCol;
    NSInteger _savedRow;
    NSInteger _savedCol;
    NSInteger _scrollTop;
    NSInteger _scrollBottom;

    uint32_t _curFg;
    uint32_t _curBg;
    uint8_t _curBold;
    uint8_t _curInverse;
    uint8_t _curUnderline;

    // Parser state
    int _state; // 0=normal, 1=ESC, 2=CSI, 3=OSC, 4=ESC_CHARSET
    char _csiBuf[128];
    int _csiLen;
    char _oscBuf[256];
    int _oscLen;

    // UTF-8 decoder state
    uint32_t _utf8Codep;
    int _utf8Rem;

    NSMutableArray<NSString *> *_scrollback;
}
@property (nonatomic, readwrite, copy) NSString *windowTitle;
@end

@implementation UKVT100Screen

- (instancetype)initWithRows:(NSInteger)rows cols:(NSInteger)cols {
    self = [super init];
    if (self) {
        _rows = MAX(10, rows);
        _cols = MAX(20, cols);
        _scrollTop = 0;
        _scrollBottom = _rows - 1;
        _curFg = DEFAULT_FG;
        _curBg = DEFAULT_BG;
        _windowTitle = @"user@unkernel: ~";
        _scrollback = [NSMutableArray array];
        _grid = (uk_cell_t *)calloc((size_t)(_rows * _cols), sizeof(uk_cell_t));
        _altGrid = (uk_cell_t *)calloc((size_t)(_rows * _cols), sizeof(uk_cell_t));
        [self resetCells:_grid count:_rows * _cols];
        [self resetCells:_altGrid count:_rows * _cols];
    }
    return self;
}

- (void)dealloc {
    if (_grid) free(_grid);
    if (_altGrid) free(_altGrid);
}

- (NSInteger)rows { return _rows; }
- (NSInteger)cols { return _cols; }
- (NSInteger)cursorRow { return _curRow; }
- (NSInteger)cursorCol { return _curCol; }

- (uk_cell_t *)activeGrid {
    return _useAltScreen ? _altGrid : _grid;
}

- (void)resetCells:(uk_cell_t *)cells count:(NSInteger)count {
    for (NSInteger i = 0; i < count; i++) {
        cells[i].ch = ' ';
        cells[i].fg = DEFAULT_FG;
        cells[i].bg = DEFAULT_BG;
        cells[i].bold = 0;
        cells[i].inverse = 0;
        cells[i].underline = 0;
    }
}

- (void)resizeWithRows:(NSInteger)rows cols:(NSInteger)cols {
    rows = MAX(10, rows);
    cols = MAX(20, cols);
    if (rows == _rows && cols == _cols) return;

    uk_cell_t *newGrid = (uk_cell_t *)calloc((size_t)(rows * cols), sizeof(uk_cell_t));
    uk_cell_t *newAlt = (uk_cell_t *)calloc((size_t)(rows * cols), sizeof(uk_cell_t));
    [self resetCells:newGrid count:rows * cols];
    [self resetCells:newAlt count:rows * cols];

    NSInteger copyR = MIN(_rows, rows);
    NSInteger copyC = MIN(_cols, cols);
    for (NSInteger r = 0; r < copyR; r++) {
        memcpy(&newGrid[r * cols], &_grid[r * _cols], (size_t)copyC * sizeof(uk_cell_t));
        memcpy(&newAlt[r * cols], &_altGrid[r * _cols], (size_t)copyC * sizeof(uk_cell_t));
    }
    free(_grid);
    free(_altGrid);
    _grid = newGrid;
    _altGrid = newAlt;
    _rows = rows;
    _cols = cols;
    _scrollTop = 0;
    _scrollBottom = _rows - 1;
    _curRow = MIN(_curRow, _rows - 1);
    _curCol = MIN(_curCol, _cols - 1);
}

- (void)clearScreen {
    [self resetCells:[self activeGrid] count:_rows * _cols];
    _curRow = 0;
    _curCol = 0;
    if (!_useAltScreen) {
        [_scrollback removeAllObjects];
    }
}

- (void)scrollUpRegionTop:(NSInteger)top bottom:(NSInteger)bottom {
    if (top < 0 || bottom >= _rows || top > bottom) return;
    uk_cell_t *g = [self activeGrid];
    if (!_useAltScreen && top == 0) {
        NSMutableString *line = [NSMutableString stringWithCapacity:(NSUInteger)_cols];
        for (NSInteger c = 0; c < _cols; c++) {
            uint32_t ch = g[c].ch;
            [line appendFormat:@"%C", (unichar)(ch >= 32 && ch <= 0xFFFF ? ch : ' ')];
        }
        NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (trimmed.length > 0 || _scrollback.count > 0) {
            [_scrollback addObject:line];
            if (_scrollback.count > MAX_SCROLLBACK) {
                [_scrollback removeObjectAtIndex:0];
            }
        }
    }
    for (NSInteger r = top; r < bottom; r++) {
        memcpy(&g[r * _cols], &g[(r + 1) * _cols], (size_t)_cols * sizeof(uk_cell_t));
    }
    [self resetCells:&g[bottom * _cols] count:_cols];
}

- (void)scrollDownRegionTop:(NSInteger)top bottom:(NSInteger)bottom {
    if (top < 0 || bottom >= _rows || top > bottom) return;
    uk_cell_t *g = [self activeGrid];
    for (NSInteger r = bottom; r > top; r--) {
        memcpy(&g[r * _cols], &g[(r - 1) * _cols], (size_t)_cols * sizeof(uk_cell_t));
    }
    [self resetCells:&g[top * _cols] count:_cols];
}

- (void)putCodepoint:(uint32_t)cp {
    if (_curCol >= _cols) {
        _curCol = 0;
        if (_curRow == _scrollBottom) {
            [self scrollUpRegionTop:_scrollTop bottom:_scrollBottom];
        } else if (_curRow < _rows - 1) {
            _curRow++;
        }
    }
    uk_cell_t *g = [self activeGrid];
    uk_cell_t *cell = &g[_curRow * _cols + _curCol];
    cell->ch = cp;
    cell->fg = _curFg;
    cell->bg = _curBg;
    cell->bold = _curBold;
    cell->inverse = _curInverse;
    cell->underline = _curUnderline;
    _curCol++;
}

- (void)handleSGR:(int *)params count:(int)count {
    if (count == 0) {
        _curFg = DEFAULT_FG;
        _curBg = DEFAULT_BG;
        _curBold = 0;
        _curInverse = 0;
        _curUnderline = 0;
        return;
    }
    int i = 0;
    while (i < count) {
        int p = params[i++];
        if (p == 0) {
            _curFg = DEFAULT_FG;
            _curBg = DEFAULT_BG;
            _curBold = 0;
            _curInverse = 0;
            _curUnderline = 0;
        } else if (p == 1) {
            _curBold = 1;
        } else if (p == 22) {
            _curBold = 0;
        } else if (p == 4) {
            _curUnderline = 1;
        } else if (p == 24) {
            _curUnderline = 0;
        } else if (p == 7) {
            _curInverse = 1;
        } else if (p == 27) {
            _curInverse = 0;
        } else if (p >= 30 && p <= 37) {
            _curFg = kAnsi16Palette[p - 30 + (_curBold ? 8 : 0)];
        } else if (p == 39) {
            _curFg = DEFAULT_FG;
        } else if (p >= 40 && p <= 47) {
            _curBg = kAnsi16Palette[p - 40];
        } else if (p == 49) {
            _curBg = DEFAULT_BG;
        } else if (p >= 90 && p <= 97) {
            _curFg = kAnsi16Palette[p - 90 + 8];
        } else if (p >= 100 && p <= 107) {
            _curBg = kAnsi16Palette[p - 100 + 8];
        } else if ((p == 38 || p == 48) && i < count) {
            int mode = params[i++];
            if (mode == 5 && i < count) {
                uint32_t rgb = color256ToRGB(params[i++]);
                if (p == 38) _curFg = rgb; else _curBg = rgb;
            } else if (mode == 2 && i + 2 < count) {
                uint32_t r = (uint32_t)(params[i++] & 0xFF);
                uint32_t g = (uint32_t)(params[i++] & 0xFF);
                uint32_t b = (uint32_t)(params[i++] & 0xFF);
                uint32_t rgb = (r << 16) | (g << 8) | b;
                if (p == 38) _curFg = rgb; else _curBg = rgb;
            }
        }
    }
}

- (void)dispatchCSIWithFinal:(char)finalChar {
    _csiBuf[_csiLen] = 0;
    BOOL priv = (_csiLen > 0 && _csiBuf[0] == '?');
    const char *p = priv ? (_csiBuf + 1) : _csiBuf;

    int params[16] = {0};
    int count = 0;
    while (*p && count < 16) {
        if (*p >= '0' && *p <= '9') {
            int v = 0;
            while (*p >= '0' && *p <= '9') {
                v = v * 10 + (*p - '0');
                p++;
            }
            params[count++] = v;
        } else if (*p == ';') {
            if (p == (priv ? _csiBuf + 1 : _csiBuf) || *(p - 1) == ';') {
                params[count++] = 0;
            }
            p++;
        } else {
            p++;
        }
    }

    int p0 = (count >= 1 && params[0] > 0) ? params[0] : 1;
    int p1 = (count >= 2 && params[1] > 0) ? params[1] : 1;
    uk_cell_t *g = [self activeGrid];

    if (priv) {
        if (finalChar == 'h' || finalChar == 'l') {
            BOOL set = (finalChar == 'h');
            for (int i = 0; i < count; i++) {
                if (params[i] == 1049 || params[i] == 47 || params[i] == 1047) {
                    if (set && !_useAltScreen) {
                        _savedRow = _curRow;
                        _savedCol = _curCol;
                        _useAltScreen = YES;
                        [self resetCells:_altGrid count:_rows * _cols];
                        _curRow = 0;
                        _curCol = 0;
                    } else if (!set && _useAltScreen) {
                        _useAltScreen = NO;
                        _curRow = MIN(_savedRow, _rows - 1);
                        _curCol = MIN(_savedCol, _cols - 1);
                    }
                }
            }
        }
        return;
    }

    switch (finalChar) {
        case 'A':
            _curRow = MAX(_scrollTop, _curRow - p0);
            break;
        case 'B':
            _curRow = MIN(_scrollBottom, _curRow + p0);
            break;
        case 'C':
            _curCol = MIN(_cols - 1, _curCol + p0);
            break;
        case 'D':
            _curCol = MAX(0, _curCol - p0);
            break;
        case 'E':
            _curRow = MIN(_scrollBottom, _curRow + p0);
            _curCol = 0;
            break;
        case 'F':
            _curRow = MAX(_scrollTop, _curRow - p0);
            _curCol = 0;
            break;
        case 'G':
            _curCol = MAX(0, MIN(_cols - 1, p0 - 1));
            break;
        case 'd':
            _curRow = MAX(0, MIN(_rows - 1, p0 - 1));
            break;
        case 'H':
        case 'f':
            _curRow = MAX(0, MIN(_rows - 1, p0 - 1));
            _curCol = MAX(0, MIN(_cols - 1, p1 - 1));
            break;
        case 'J': {
            int mode = (count >= 1) ? params[0] : 0;
            if (mode == 2 || mode == 3) {
                [self resetCells:g count:_rows * _cols];
            } else if (mode == 0) {
                NSInteger idx = _curRow * _cols + _curCol;
                [self resetCells:&g[idx] count:(_rows * _cols - idx)];
            } else if (mode == 1) {
                NSInteger idx = _curRow * _cols + _curCol;
                [self resetCells:g count:idx + 1];
            }
            break;
        }
        case 'K': {
            int mode = (count >= 1) ? params[0] : 0;
            NSInteger rowStart = _curRow * _cols;
            if (mode == 0 && _curCol < _cols) {
                [self resetCells:&g[rowStart + _curCol] count:(_cols - _curCol)];
            } else if (mode == 1) {
                [self resetCells:&g[rowStart] count:MIN(_cols, _curCol + 1)];
            } else if (mode == 2) {
                [self resetCells:&g[rowStart] count:_cols];
            }
            break;
        }
        case 'L': {
            for (int i = 0; i < p0; i++) {
                [self scrollDownRegionTop:_curRow bottom:_scrollBottom];
            }
            break;
        }
        case 'M': {
            for (int i = 0; i < p0; i++) {
                [self scrollUpRegionTop:_curRow bottom:_scrollBottom];
            }
            break;
        }
        case 'P': {
            NSInteger rowStart = _curRow * _cols;
            NSInteger n = MIN(p0, _cols - _curCol);
            if (n > 0) {
                memmove(&g[rowStart + _curCol],
                        &g[rowStart + _curCol + n],
                        (size_t)(_cols - _curCol - n) * sizeof(uk_cell_t));
                [self resetCells:&g[rowStart + _cols - n] count:n];
            }
            break;
        }
        case 'X': {
            NSInteger rowStart = _curRow * _cols;
            NSInteger n = MIN(p0, _cols - _curCol);
            if (n > 0) {
                [self resetCells:&g[rowStart + _curCol] count:n];
            }
            break;
        }
        case 'r': {
            NSInteger top = MAX(0, p0 - 1);
            NSInteger bot = (count >= 2 && params[1] > 0) ? MIN(_rows - 1, params[1] - 1) : (_rows - 1);
            if (top < bot) {
                _scrollTop = top;
                _scrollBottom = bot;
                _curRow = 0;
                _curCol = 0;
            }
            break;
        }
        case 'm':
            [self handleSGR:params count:count];
            break;
        default:
            break;
    }
}

- (void)feedData:(NSData *)data {
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger len = data.length;

    for (NSUInteger i = 0; i < len; i++) {
        uint8_t b = bytes[i];

        if (_state == 3) { // OSC
            if (b == 0x07 || b == 0x9C) {
                _oscBuf[_oscLen] = 0;
                if (_oscLen > 2 && (_oscBuf[0] == '0' || _oscBuf[0] == '2') && _oscBuf[1] == ';') {
                    self.windowTitle = [NSString stringWithUTF8String:_oscBuf + 2] ?: self.windowTitle;
                }
                _state = 0;
            } else if (b == 0x1B && i + 1 < len && bytes[i + 1] == '\\') {
                i++;
                _oscBuf[_oscLen] = 0;
                if (_oscLen > 2 && (_oscBuf[0] == '0' || _oscBuf[0] == '2') && _oscBuf[1] == ';') {
                    self.windowTitle = [NSString stringWithUTF8String:_oscBuf + 2] ?: self.windowTitle;
                }
                _state = 0;
            } else if (_oscLen < (int)sizeof(_oscBuf) - 1) {
                _oscBuf[_oscLen++] = (char)b;
            }
            continue;
        }

        if (_state == 2) { // CSI
            if (b >= 0x40 && b <= 0x7E) {
                [self dispatchCSIWithFinal:(char)b];
                _state = 0;
            } else if (_csiLen < (int)sizeof(_csiBuf) - 1) {
                _csiBuf[_csiLen++] = (char)b;
            } else {
                _state = 0;
            }
            continue;
        }

        if (_state == 4) { // ESC ( / ) charset
            _state = 0;
            continue;
        }

        if (_state == 1) { // ESC
            if (b == '[') {
                _state = 2;
                _csiLen = 0;
            } else if (b == ']') {
                _state = 3;
                _oscLen = 0;
            } else if (b == '(' || b == ')' || b == '*' || b == '+') {
                _state = 4;
            } else if (b == 'M') { // Reverse Index
                if (_curRow == _scrollTop) {
                    [self scrollDownRegionTop:_scrollTop bottom:_scrollBottom];
                } else if (_curRow > 0) {
                    _curRow--;
                }
                _state = 0;
            } else if (b == '7') {
                _savedRow = _curRow;
                _savedCol = _curCol;
                _state = 0;
            } else if (b == '8') {
                _curRow = _savedRow;
                _curCol = _savedCol;
                _state = 0;
            } else if (b == 'c') {
                [self clearScreen];
                _state = 0;
            } else {
                _state = 0;
            }
            continue;
        }

        // Normal state
        if (b == 0x1B) {
            _state = 1;
            _utf8Rem = 0;
        } else if (b == '\r') {
            _curCol = 0;
        } else if (b == '\n' || b == '\v' || b == '\f') {
            if (_curRow == _scrollBottom) {
                [self scrollUpRegionTop:_scrollTop bottom:_scrollBottom];
            } else if (_curRow < _rows - 1) {
                _curRow++;
            }
        } else if (b == '\b' || b == 0x7F) {
            if (_curCol > 0) _curCol--;
        } else if (b == '\t') {
            NSInteger nextTab = ((_curCol / 8) + 1) * 8;
            _curCol = MIN(_cols - 1, nextTab);
        } else if (b < 0x20) {
            // ignore other C0 controls
        } else if (b < 0x80) {
            _utf8Rem = 0;
            [self putCodepoint:b];
        } else {
            if ((b & 0xE0) == 0xC0) {
                _utf8Codep = b & 0x1F;
                _utf8Rem = 1;
            } else if ((b & 0xF0) == 0xE0) {
                _utf8Codep = b & 0x0F;
                _utf8Rem = 2;
            } else if ((b & 0xF8) == 0xF0) {
                _utf8Codep = b & 0x07;
                _utf8Rem = 3;
            } else if ((b & 0xC0) == 0x80 && _utf8Rem > 0) {
                _utf8Codep = (_utf8Codep << 6) | (b & 0x3F);
                _utf8Rem--;
                if (_utf8Rem == 0) {
                    [self putCodepoint:_utf8Codep];
                }
            } else {
                _utf8Rem = 0;
            }
        }
    }
}

- (NSAttributedString *)renderAttributedStringWithFont:(UIFont *)font showCursor:(BOOL)showCursor {
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] init];
    NSDictionary *scrollAttrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: colorFromRGB(0x8B949E)
    };

    if (!_useAltScreen && _scrollback.count > 0) {
        NSInteger startIdx = MAX(0, (NSInteger)_scrollback.count - 120);
        for (NSInteger i = startIdx; i < (NSInteger)_scrollback.count; i++) {
            NSString *s = [_scrollback[(NSUInteger)i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            [result appendAttributedString:[[NSAttributedString alloc] initWithString:[s stringByAppendingString:@"\n"] attributes:scrollAttrs]];
        }
    }

    uk_cell_t *g = [self activeGrid];
    for (NSInteger r = 0; r < _rows; r++) {
        NSInteger c = 0;
        while (c < _cols) {
            uk_cell_t first = g[r * _cols + c];
            BOOL isCursor = (showCursor && r == _curRow && c == _curCol);
            uint32_t fg = first.inverse ? first.bg : first.fg;
            uint32_t bg = first.inverse ? first.fg : first.bg;
            if (isCursor) {
                fg = 0x0A0C10;
                bg = 0x38BDF8;
            }

            NSMutableString *run = [NSMutableString string];
            while (c < _cols) {
                uk_cell_t cur = g[r * _cols + c];
                BOOL curIsCursor = (showCursor && r == _curRow && c == _curCol);
                uint32_t cfg = cur.inverse ? cur.bg : cur.fg;
                uint32_t cbg = cur.inverse ? cur.fg : cur.bg;
                if (curIsCursor) {
                    cfg = 0x0A0C10;
                    cbg = 0x38BDF8;
                }
                if (cfg != fg || cbg != bg) break;
                uint32_t ch = cur.ch;
                if (ch < 32 || ch > 0xFFFF) ch = ' ';
                [run appendFormat:@"%C", (unichar)ch];
                c++;
            }

            NSMutableDictionary *attrs = [NSMutableDictionary dictionaryWithCapacity:3];
            attrs[NSFontAttributeName] = font;
            attrs[NSForegroundColorAttributeName] = colorFromRGB(fg);
            if (bg != DEFAULT_BG) {
                attrs[NSBackgroundColorAttributeName] = colorFromRGB(bg);
            }
            [result appendAttributedString:[[NSAttributedString alloc] initWithString:run attributes:attrs]];
        }
        if (r < _rows - 1) {
            [result appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:@{NSFontAttributeName: font}]];
        }
    }
    return result;
}

- (NSString *)plainTextSnapshot {
    NSMutableString *s = [NSMutableString string];
    uk_cell_t *g = [self activeGrid];
    for (NSInteger r = 0; r < _rows; r++) {
        for (NSInteger c = 0; c < _cols; c++) {
            uint32_t ch = g[r * _cols + c].ch;
            [s appendFormat:@"%C", (unichar)(ch >= 32 && ch <= 0xFFFF ? ch : ' ')];
        }
        [s appendString:@"\n"];
    }
    return s;
}

@end
