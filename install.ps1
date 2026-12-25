# HYDRA v1.0.1 - Windows user-local installation script
# Requires Python >= 3.8. No elevation, pip packages, or background service.
# Installs only hydra.py and hydra.cmd in %LOCALAPPDATA%\HYDRA.
& {
    $ErrorActionPreference = 'Stop'
    if ($env:OS -ne 'Windows_NT') {
        throw 'This installer is for Windows PowerShell. HYDRA itself supports Windows, macOS and Linux.'
    }
    if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        throw 'LOCALAPPDATA is not set.'
    }

    Write-Host 'HYDRA / Installing v1.0.1' -ForegroundColor Cyan
    $python = $null
    foreach ($name in @('py.exe', 'python.exe', 'python3.exe')) {
        $candidate = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $candidate) { continue }
        if ($candidate.Source -like '*\Microsoft\WindowsApps\*') { continue }
        $prefix = @()
        if ($name -eq 'py.exe') { $prefix = @('-3') }
        try {
            $output = & $candidate.Source @prefix -c 'import sys; sys.exit(1) if sys.version_info < (3,8) else print(sys.executable)' 2>$null
            if ($LASTEXITCODE -eq 0 -and $output) {
                $path = [string]($output | Select-Object -Last 1)
                if (Test-Path -LiteralPath $path -PathType Leaf) { $python = $path; break }
            }
        } catch { continue }
    }
    if (-not $python) {
        throw 'Python 3.8 or newer was not found. Install Python from https://www.python.org/downloads/windows/ and run this installer again.'
    }

    $root = Join-Path $env:LOCALAPPDATA 'HYDRA'
    [void][IO.Directory]::CreateDirectory($root)
    $cli = Join-Path $root 'hydra.py'
    $launcher = Join-Path $root 'hydra.cmd'
    $source = @'
#!/usr/bin/env python3
"""HYDRA - a small, dependency-free terminal search assistant."""
import argparse
import ast
import json
import operator
import os
import re
import sys
import textwrap
from html.parser import HTMLParser
from urllib.parse import parse_qs, quote, urlencode, urljoin, urlsplit
from urllib.request import Request, urlopen
from http.client import HTTPException

VERSION = "1.0.1"
TIMEOUT = 5
MAX_BYTES = 900_000
SKY = "\033[38;5;117m"
BOLD = "\033[1m"
DIM = "\033[2m"
RESET = "\033[0m"
COLOR = False
# Actual wordmark: HYDRA.
BANNER = r"""
 _   _ __   ______  ____      _
| | | |\ \ / /  _ \|  _ \    / \
| |_| | \ V /| | | | |_) |  / _ \
|  _  |  | | | |_| |  _ <  / ___ \
|_| |_|  |_| |____/|_| \_\/_/   \_\
""".strip("\n")


def init_color(no_color=False):
    global COLOR
    COLOR = sys.stdout.isatty() and not no_color and "NO_COLOR" not in os.environ and os.environ.get("TERM") != "dumb"
    if COLOR and os.name == "nt":
        try:
            import ctypes
            kernel = ctypes.windll.kernel32
            kernel.GetStdHandle.restype = ctypes.c_void_p
            kernel.GetConsoleMode.argtypes = (ctypes.c_void_p, ctypes.POINTER(ctypes.c_ulong))
            kernel.SetConsoleMode.argtypes = (ctypes.c_void_p, ctypes.c_ulong)
            handle = kernel.GetStdHandle(-11)
            mode = ctypes.c_ulong()
            COLOR = bool(kernel.GetConsoleMode(handle, ctypes.byref(mode))
                         and kernel.SetConsoleMode(handle, mode.value | 4))
        except (AttributeError, OSError):
            COLOR = False


def paint(s, *styles):
    return "".join(styles) + s + RESET if COLOR else s


def clean(s):
    # Strip terminal control sequences / control characters received from the web.
    s = re.sub(r"\x1b\[[0-?]*[ -/]*[@-~]", "", str(s or ""))
    return "".join(c for c in s if c in "\n\t" or (ord(c) >= 32 and not 127 <= ord(c) <= 159))


def compact(s):
    return " ".join(clean(s).split())


def heading(s):
    print(paint(s, SKY, BOLD))


def wrap(s, width=84):
    return textwrap.fill(s, width=width, break_long_words=False, break_on_hyphens=False)


def fetch(url, *, data=None, timeout=TIMEOUT, limit=MAX_BYTES, headers=None):
    h = {"User-Agent": "HYDRA-CLI/1.0 (personal terminal search assistant)", "Accept": "*/*"}
    h.update(headers or {})
    with urlopen(Request(url, data=data, headers=h), timeout=timeout) as resp:
        return resp.read(limit).decode("utf-8", errors="replace")


def valid_url(url):
    try:
        p = urlsplit(url)
        return p.scheme in ("http", "https") and bool(p.hostname) and not p.username and not p.password
    except ValueError:
        return False


def result_url(href):
    url = urljoin("https://duckduckgo.com", href)
    try:
        parsed = urlsplit(url)
        if parsed.hostname in ("duckduckgo.com", "www.duckduckgo.com") and parsed.path.startswith("/l/"):
            url = parse_qs(parsed.query).get("uddg", [""])[0]
        return clean(url) if valid_url(url) else ""
    except ValueError:
        return ""


class SearchParser(HTMLParser):
    def __init__(self, limit):
        super().__init__(convert_charrefs=True)
        self.limit = limit
        self.results = []
        self.field = None
        self.end_tag = None
        self.depth = 0
        self.parts = []
        self.href = ""
        self.current = None

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        classes = set(attrs.get("class", "").split())
        if self.field:
            if tag == self.end_tag:
                self.depth += 1
            return
        if tag == "a" and "result__a" in classes:
            if self.current:
                self.commit()
            self.field = "title"
            self.href = attrs.get("href", "")
        elif self.current and "result__snippet" in classes:
            self.field = "snippet"
        else:
            return
        self.parts = []
        self.end_tag, self.depth = tag, 1

    def handle_data(self, data):
        if self.field:
            self.parts.append(data)

    def handle_endtag(self, tag):
        if self.field and tag == self.end_tag:
            self.depth -= 1
            if self.depth:
                return
            value = compact("".join(self.parts))
            if self.field == "title":
                self.current = {"title": value, "url": result_url(self.href), "snippet": ""}
            elif self.current:
                self.current["snippet"] = value
                self.commit()
            self.field = None

    def commit(self):
        item = self.current
        self.current = None
        if item and item["url"] and item["title"] and len(self.results) < self.limit:
            if not any(row["url"] == item["url"] for row in self.results):
                self.results.append(item)

    def finish(self):
        self.commit()
        return self.results


def web_search(query, limit):
    # Public no-JavaScript search page; no keys or external Python modules.
    url = "https://html.duckduckgo.com/html/?" + urlencode({"q": query})
    parser = SearchParser(limit)
    parser.feed(fetch(url))
    parser.close()
    return parser.finish()


def wiki_search(query, limit):
    # Independent fallback when the general web search page is unavailable.
    # Search excerpts, not synthesized answers.
    url = "https://en.wikipedia.org/w/api.php?" + urlencode({
        "action": "query", "list": "search", "srsearch": query,
        "srlimit": min(limit, 10), "format": "json", "utf8": 1
    })
    payload = json.loads(fetch(url))
    results = []
    for row in payload.get("query", {}).get("search", []):
        parser = TextParser()
        parser.feed(row.get("snippet", ""))
        title = compact(row.get("title", ""))
        if title:
            results.append({"title": title, "snippet": compact("".join(parser.parts)),
                            "url": "https://en.wikipedia.org/wiki/" + quote(title.replace(" ", "_"))})
    return results


class TextParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.parts = []

    def handle_data(self, data):
        self.parts.append(data)


# Small, authored offline answers. No model is loaded.
FACTS = {
    "python": "Python is a high-level programming language known for readable syntax. It is used for automation, web apps, data science, and AI.",
    "api": "An API (Application Programming Interface) is a defined way for software to communicate. For example, a weather app uses an API to request forecast data from a server.",
    "iot": "The Internet of Things (IoT) is a network of physical devices that collect data, communicate, and sometimes control equipment. An ESP32 sending sensor readings over Wi-Fi is an IoT example.",
    "ram": "RAM is temporary working memory used by running programs. Its contents normally disappear when the computer loses power.",
    "cpu": "A CPU (Central Processing Unit) executes program instructions and performs arithmetic and logical operations.",
    "html": "HTML (HyperText Markup Language) describes the structure of web pages. CSS controls appearance, and JavaScript adds behavior.",
    "sql": "SQL (Structured Query Language) is used to query and modify relational databases, such as selecting rows from a table.",
    "git": "Git is a distributed version control system that tracks changes to files and lets developers work together using commits and branches.",
    "oop": "Object-oriented programming organizes software around objects that combine data and behavior. Common principles include encapsulation, abstraction, inheritance, and polymorphism.",
    "llm": "A large language model (LLM) is a neural network trained on large amounts of text to predict and generate language. Its answers can contain errors.",
    "rag": "Retrieval-augmented generation (RAG) retrieves relevant information from external sources and supplies it to a language model when generating an answer.",
    "machine learning": "Machine learning is a branch of AI in which systems learn patterns from data to make predictions or decisions.",
    "esp32": "ESP32 is a family of microcontrollers commonly used in embedded systems and IoT projects. Many variants include Wi-Fi and Bluetooth.",
    "arduino": "Arduino is a microcontroller development platform with boards and a programming environment for building embedded electronics projects.",
    "algorithm": "An algorithm is a finite sequence of well-defined steps for solving a problem.",
    "data structure": "A data structure organizes information so operations such as access, insertion, deletion, and search can be performed efficiently.",
    "binary search": "Binary search finds a value in a sorted sequence by repeatedly halving the search range. Its time complexity is O(log n).",
    "dfs": "Depth-first search explores a graph or tree along one branch before backtracking. A stack or recursion can be used.",
    "bfs": "Breadth-first search explores a graph level by level using a queue. It can find shortest paths in unweighted graphs.",
    "recursion": "Recursion is when a function calls itself on a smaller problem until it reaches a base case.",
}

CODES = {
    ("python", "hello world"): 'print("Hello, World!")',
    ("python", "factorial"): 'n = int(input("Number: "))\nif n < 0:\n    print("Enter a non-negative number.")\nelse:\n    result = 1\n    for i in range(2, n + 1):\n        result *= i\n    print(result)',
    ("python", "fibonacci"): 'a, b = 0, 1\nfor _ in range(10):\n    print(a, end=" ")\n    a, b = b, a + b',
    ("python", "prime"): 'n = int(input("Number: "))\nis_prime = n > 1 and all(n % i for i in range(2, int(n ** 0.5) + 1))\nprint("Prime" if is_prime else "Not prime")',
    ("python", "palindrome"): 's = input("Text: ")\nprint("Palindrome" if s == s[::-1] else "Not palindrome")',
    ("python", "binary search"): 'def binary_search(a, target):\n    low, high = 0, len(a) - 1\n    while low <= high:\n        mid = (low + high) // 2\n        if a[mid] == target:\n            return mid\n        if a[mid] < target:\n            low = mid + 1\n        else:\n            high = mid - 1\n    return -1\n\nprint(binary_search([1, 3, 5, 7], 5))',
    ("python", "even odd"): 'n = int(input("Number: "))\nprint("Even" if n % 2 == 0 else "Odd")',
    ("python", "bubble sort"): 'a = [5, 2, 4, 1]\nfor i in range(len(a) - 1):\n    for j in range(len(a) - i - 1):\n        if a[j] > a[j + 1]:\n            a[j], a[j + 1] = a[j + 1], a[j]\nprint(a)',
    ("c", "hello world"): '#include <stdio.h>\nint main(void) {\n    printf("Hello, World!\\n");\n    return 0;\n}',
    ("c", "factorial"): '#include <stdio.h>\nint main(void) {\n    int n; unsigned long long f = 1;\n    if (scanf("%d", &n) != 1 || n < 0 || n > 20) return 1;\n    for (int i = 2; i <= n; i++) f *= i;\n    printf("%llu\\n", f);\n    return 0;\n}',
    ("c", "even odd"): '#include <stdio.h>\nint main(void) {\n    int n;\n    if (scanf("%d", &n) != 1) return 1;\n    puts(n % 2 == 0 ? "Even" : "Odd");\n    return 0;\n}',
    ("cpp", "hello world"): '#include <iostream>\nint main() {\n    std::cout << "Hello, World!\\n";\n}',
    ("java", "hello world"): 'class Main {\n    public static void main(String[] args) {\n        System.out.println("Hello, World!");\n    }\n}',
    ("arduino", "blink"): 'void setup() {\n  pinMode(LED_BUILTIN, OUTPUT);\n}\nvoid loop() {\n  digitalWrite(LED_BUILTIN, HIGH);\n  delay(1000);\n  digitalWrite(LED_BUILTIN, LOW);\n  delay(1000);\n}',
    ("javascript", "hello world"): 'console.log("Hello, World!");',
}


def normalized(q):
    return " ".join(q.lower().strip(" ?.!").split())


def offline_fact(q):
    q = normalized(q)
    q = re.sub(r"^(what (is|are)|define|explain|tell me about)\s+", "", q)
    q = re.sub(r"^(a|an|the)\s+", "", q)
    return FACTS.get(q)


def code_example(q):
    q = normalized(q).replace("c++", "cpp")
    language = None
    for candidate in ("javascript", "arduino", "python", "java", "cpp", "c"):
        if re.search(r"\b" + candidate + r"\b", q):
            language = candidate
            break
    language = language or "python"
    # Exact topic phrases; do not pretend a short example meets a complex request.
    q = re.sub(r"\b(" + language + r"|code|program|example|simple|basic|write|a|in|for|to|find|calculate|print)\b", " ", q)
    q = normalized(q)
    q = {"led blink": "blink", "blink led": "blink", "fibonacci series": "fibonacci",
         "prime number": "prime", "odd even": "even odd", "even or odd": "even odd",
         "check palindrome": "palindrome"}.get(q, q)
    sample = CODES.get((language, q))
    return (language, sample) if sample else None


OPS = {ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul,
       ast.Div: operator.truediv, ast.FloorDiv: operator.floordiv,
       ast.Mod: operator.mod, ast.Pow: operator.pow, ast.UAdd: operator.pos,
       ast.USub: operator.neg}


def calculate(query):
    if len(query) > 120 or not re.fullmatch(r"[0-9 .()+*/%\-]+", query):
        raise ValueError("Use only numbers and arithmetic operators.")

    def evaluate(node):
        if isinstance(node, ast.Constant) and type(node.value) in (int, float):
            value = node.value
        elif isinstance(node, ast.UnaryOp) and type(node.op) in OPS:
            value = OPS[type(node.op)](evaluate(node.operand))
        elif isinstance(node, ast.BinOp) and type(node.op) in OPS:
            a, b = evaluate(node.left), evaluate(node.right)
            if isinstance(node.op, ast.Pow) and (abs(b) > 50 or abs(a) > 1e10):
                raise ValueError("Exponent too large.")
            value = OPS[type(node.op)](a, b)
        else:
            raise ValueError("Unsupported expression.")
        if type(value) not in (int, float) or abs(value) > 1e100 or value != value:
            raise ValueError("Result is outside the supported range.")
        return value
    return evaluate(ast.parse(query, mode="eval").body)


def local_ai(query, mode, model):
    # Only explicit --model use; no local process launched by HYDRA.
    body = json.dumps({
        "model": model, "stream": False,
        "messages": [
            {"role": "system", "content": "Answer clearly and briefly. If asked for code, give a small example and mention its language. Admit uncertainty. You have no live web access."},
            {"role": "user", "content": ("Give a code example: " if mode == "code" else "") + query}
        ],
        "options": {"num_predict": 384, "num_ctx": 2048}
    }).encode()
    data = json.loads(fetch("http://127.0.0.1:11434/api/chat", data=body,
                            timeout=45, limit=300_000,
                            headers={"Content-Type": "application/json"}))
    return clean(data["message"]["content"]).strip()


def display_results(results, provider, mode):
    heading("WEB RESULTS  /  " + provider)
    if mode == "ask":
        print("Source excerpts (not an AI-generated answer):")
    elif mode == "code":
        print("No built-in example for this request. Related web sources:")
    for i, row in enumerate(results, 1):
        print()
        print(paint(f"{i:02d}  {row['title']}", SKY, BOLD))
        if row["snippet"]:
            print(wrap(row["snippet"][:600]))
        print(paint(row["url"], SKY))


def search(query, mode, limit):
    if mode != "web":
        prompt = " ".join(query.split())
        if mode == "ask":
            fact = offline_fact(prompt)
            if fact:
                heading("QUICK ANSWER  /  OFFLINE")
                print(wrap(fact))
                return 0
        if mode == "code" or re.search(r"\b(code|program|python|arduino|java|javascript|cpp|c)\b", prompt.lower()):
            example = code_example(prompt)
            if example:
                heading("CODE EXAMPLE  /  " + example[0].upper())
                print(example[1])
                return 0

    if mode != "web" and ARGS.model:
        try:
            answer = local_ai(query, mode, ARGS.model)
            if answer:
                heading("LOCAL AI  /  " + ARGS.model)
                print(answer)
                return 0
        except (OSError, ValueError, KeyError, HTTPException):
            print("Local model unavailable. Trying web search instead.", file=sys.stderr)
    if ARGS.offline:
        print("Internet search disabled." if mode == "web" else "No matching built-in answer. Enable internet search or use a configured local model.")
        return 1

    web_query = query + (" code example" if mode == "code" else "")
    if sys.stdout.isatty():
        print(paint("Searching the web...", SKY), flush=True)
    try:
        results = web_search(web_query, limit)
        if results:
            display_results(results, "DuckDuckGo", mode)
            return 0
    except (OSError, ValueError, HTTPException):
        pass
    try:
        results = wiki_search(web_query, limit)
        if results:
            display_results(results, "Wikipedia fallback", mode)
            return 0
    except (OSError, ValueError, HTTPException):
        pass
    print("No results available. Check your internet connection or provider availability.")
    print("Search manually: https://duckduckgo.com/?" + urlencode({"q": web_query}))
    return 1


def parse_command(line):
    line = line.strip()
    command, _, rest = line.partition(" ")
    command = command.lower()
    if command in ("web", "search", "ask", "code", "calc"):
        return ("web" if command == "search" else command, rest.strip())
    if command in ("/exit", "exit", "quit", "/quit", "/help", "help", "/clear", "clear"):
        return command.lstrip("/"), ""
    return "ask", line


def run_line(line, limit):
    mode, query = parse_command(line)
    if mode in ("exit", "quit"):
        return None
    if mode == "help":
        show_help()
        return 0
    if mode == "clear":
        if sys.stdout.isatty():
            if COLOR:
                print("\033[2J\033[H", end="", flush=True)
            else:
                os.system("cls" if os.name == "nt" else "clear")
            banner()
        return 0
    if not query:
        print("Enter a question or type /help.")
        return 1
    if len(query) > 500:
        print("Please keep queries under 500 characters.")
        return 1
    if mode == "calc":
        try:
            heading("CALCULATOR")
            print(calculate(query))
            return 0
        except (ValueError, SyntaxError, ArithmeticError) as e:
            print("Invalid calculation: " + compact(e))
            return 1
    return search(query, mode, limit)


def show_help():
    heading("COMMANDS")
    print("  <question>          Ask a question")
    print("  web <keywords>      Live web results and links")
    print("  ask <question>       Offline answer or sourced web results")
    print("  code <request>       Basic code example or related sources")
    print("  calc <expression>    Offline arithmetic")
    print("  /clear               Clear terminal")
    print("  /help                Show commands")
    print("  /exit                Leave HYDRA")
    print("\nExamples:  what is API | code python factorial | web ESP32 datasheet | calc 24*7")


def banner():
    heading(BANNER)
    print(paint("  H Y D R A   /   TERMINAL SEARCH", SKY, BOLD))
    print(paint("  v" + VERSION + "  |  type /help for commands", DIM))
    print()


def main():
    global ARGS
    p = argparse.ArgumentParser(description="HYDRA: lightweight terminal search and Q&A.")
    p.add_argument("query", nargs="*", help="Question or command; omit for interactive mode.")
    p.add_argument("--limit", type=int, default=4, choices=range(1, 11), metavar="1-10", help="Number of search results.")
    p.add_argument("--offline", action="store_true", help="Disable internet search.")
    p.add_argument("--no-color", action="store_true", help="Plain text for older terminals.")
    p.add_argument("--model", default="", help="Optional installed Ollama model (higher resource use).")
    p.add_argument("--version", action="version", version="HYDRA " + VERSION)
    ARGS = p.parse_args()
    init_color(ARGS.no_color)
    if ARGS.query:
        result = run_line(" ".join(ARGS.query), ARGS.limit)
        return result if result is not None else 0
    banner()
    while True:
        try:
            line = input(paint("hydra > ", SKY, BOLD))
            if not line.strip():
                continue
            print()
            if run_line(line, ARGS.limit) is None:
                break
            print()
        except EOFError:
            print()
            break
        except KeyboardInterrupt:
            print("\nCancelled. Type /exit to quit.")
    print(paint("HYDRA closed.", SKY))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
'@
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($cli, $source + [Environment]::NewLine, $utf8)

    # A CMD shim works from both PowerShell and cmd.exe.
    # Percent characters in a fixed executable path are escaped for CMD.
    $escapedPython = $python.Replace('%','%%')
    $lines = @('@echo off', 'setlocal DisableDelayedExpansion', ('"' + $escapedPython + '" "%~dp0hydra.py" %*'), 'exit /b %errorlevel%')
    [IO.File]::WriteAllLines($launcher, [string[]]$lines, $utf8)

    & $python $cli --version
    if ($LASTEXITCODE -ne 0) { throw 'HYDRA startup check failed.' }

    # Preserve existing PATH entries; add the install directory once.
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $entries = @($userPath -split ';' | Where-Object { $_.Trim() -ne '' -and $_.Trim().TrimEnd('\') -ine $root.TrimEnd('\') })
    $newPath = (@($root) + $entries) -join ';'
    [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')

    $sessionEntries = @($env:Path -split ';' | Where-Object { $_.Trim() -ne '' -and $_.Trim().TrimEnd('\') -ine $root.TrimEnd('\') })
    $env:Path = (@($root) + $sessionEntries) -join ';'

    Write-Host 'HYDRA installed successfully.' -ForegroundColor Cyan
    Write-Host 'Run: hydra' -ForegroundColor Cyan
    Write-Host "Install directory: $root"
}
