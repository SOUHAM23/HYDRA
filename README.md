# HYDRA 1.0.1

Lightweight, dependency-free CLI search and coding assistant.

A sky-blue terminal assistant for web search, basic Q&A and code examples.

## Installation

HYDRA requires Python 3.8 or newer. No AI model, API key, or third-party runtime dependencies are required.

### Windows (PowerShell)

Review the [installer source](install.ps1) before running downloaded code.

```powershell
irm "https://hydra-terminal-search.vercel.app/install.ps1" | iex
hydra
```

The installer detects Python and installs HYDRA in the current user's local application directory, with a launcher on the user PATH. No administrator access is required. Full Windows installation testing is pending.

### Windows, macOS and Linux (pip)

Install directly from this repository (requires Git and pip):

```sh
python -m pip install git+https://github.com/SOUHAM23/HYDRA.git
hydra
```

Or download the [universal Python wheel](dist/hydra_terminal_search-1.0.1-py3-none-any.whl) and install it from your download directory:

```sh
python -m pip install hydra_terminal_search-1.0.1-py3-none-any.whl
```

If the scripts folder is not on PATH, use `python -m hydra_terminal_search`.
On macOS/Linux, you may need `python3`; on Windows, `py -3` also works.
Use a virtual environment if your system Python disallows global pip installs.

PyPI publication is pending. The exact distribution name `hydra` already belongs to another project, so the proposed package name is `hydra-terminal-search`. The installed command remains `hydra`.

Older terminals fall back to plain text. Use `--no-color` if needed.

## Usage

```text
hydra > what is API
hydra > code python factorial
hydra > code C even odd
hydra > code Arduino blink
hydra > web ESP32 datasheet
hydra > calc 24*(7+1)
hydra > /exit
```

A plain question uses ask mode. Built-in answers and code examples return
immediately. Otherwise HYDRA fetches source snippets and links.
Use `web` to always request a web search; `code` requests a code example.

You can run one-off commands directly without entering the interactive prompt:

```sh
hydra --offline ask "what is IoT"
hydra code python factorial
hydra --limit 3 web "Arduino Uno pinout"
hydra calc "12*8"
```

## Low-resource design

- Python standard library only; no dependencies to install.
- On-demand HTTP requests. No startup downloads or persistent processes.
- Small built-in definitions and code example catalog. No local AI loaded by default.
- Up to 4 search results by default, adjustable from 1 to 10.
- Each provider HTTP request has a 5-second socket timeout, so web searches can
  take several seconds; actual end-to-end timing depends on the network.
- Search HTML is capped at 900 KB per request. No search history is stored.
- `--offline` disables external search; known facts, examples and arithmetic remain.

The original standalone release measured about 89 ms of wall time and 17.3 MiB
peak resident memory (including Python) on the development Linux environment.
This is an illustrative local measurement, not a requirement or guarantee.

## Optional AI answers (not recommended on low-memory computers)

If you already run Ollama locally, you may select an already-installed model:

```sh
hydra --model mistral
```

HYDRA sends questions to the local Ollama server only when its built-in answer
does not match and the mode is not `web`. This feature requires substantially
more memory for the model itself. HYDRA does not download or start a model.
AI answers are clearly labeled and have no live search context.

## Web behavior and limitations

The default web provider is DuckDuckGo's public HTML search page; if that
fails, HYDRA tries Wikipedia's search API. Search snippets are not original AI
answers and may be incomplete. Your search terms are sent to the selected
provider; do not search for secrets. Website availability, rate limits,
anti-bot measures, and changes in page structure can prevent results.
HYDRA does not attempt to bypass a blocked provider. On failure it prints
a manual search URL. It is an independent CLI, not a Google product.

A live DuckDuckGo query returned results in the development environment.
The parser and Wikipedia response handling are also tested against controlled
responses. Provider availability on your computer may differ.

## Developer tests

```sh
python -m pip install -e .
python -m unittest discover -s tests -v
```

The tests do not require the internet. The CLI implementation is in `src/hydra_terminal_search/cli.py`.

