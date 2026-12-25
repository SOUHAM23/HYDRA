import unittest
from unittest.mock import patch
from hydra_terminal_search import cli as hydra
import subprocess
import sys
import json
MODULE = "-m"
PACKAGE = "hydra_terminal_search"

class HydraTests(unittest.TestCase):
    def test_basic_fact(self):
        self.assertIn("Application Programming Interface", hydra.offline_fact("What is an API?"))
        self.assertIsNone(hydra.offline_fact("what is the weather"))

    def test_code(self):
        lang, code = hydra.code_example("write a simple factorial program in C")
        self.assertEqual(lang, "c")
        self.assertIn("int main", code)
        self.assertIsNone(hydra.code_example("Python factorial using recursion"))
        self.assertEqual(hydra.code_example("arduino led blink")[0], "arduino")
        self.assertEqual(hydra.code_example("C++ hello world")[0], "cpp")

    def test_calculation(self):
        self.assertEqual(hydra.calculate("24*(7+1)"), 192)
        self.assertEqual(hydra.calculate("2**8"), 256)
        for value in ['__import__("os")', "2**5000", "1/0", "1<<2"]:
            with self.assertRaises((ValueError, SyntaxError, ArithmeticError)):
                hydra.calculate(value)

    def test_parser(self):
        html = """
        <a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fpython.org%2F">Python <b>Docs</b></a>
        <a class="result__snippet">Official <b>docs</b>.</a>
        <a class="result__a" href="https://example.org/">Other</a>
        <div class="result__snippet">Example snippet.</div>
        <a class="result__a" href="javascript:alert(1)">Bad</a>
        """
        parser = hydra.SearchParser(5)
        parser.feed(html)
        results = parser.finish()
        self.assertEqual(len(results), 2)
        self.assertEqual(results[0], {"title":"Python Docs", "url":"https://python.org/", "snippet":"Official docs."})

    def test_web_mock(self):
        with patch.object(hydra, "fetch", return_value='<a class="result__a" href="https://example.org/">A</a>'):
            self.assertEqual(hydra.web_search("example", 4)[0]["title"], "A")

    def test_wiki_mock(self):
        data = {"query":{"search":[{"title":"Python (programming language)","snippet":"A <span>language</span>."}]}}
        with patch.object(hydra, "fetch", return_value=json.dumps(data)):
            self.assertEqual(hydra.wiki_search("python", 4)[0]["snippet"], "A language.")

    def test_clean(self):
        self.assertEqual(hydra.clean("\033[31mtest\033[0m\a"), "test")
        self.assertFalse(hydra.valid_url("javascript:alert(1)"))

    def test_cli(self):
        p = subprocess.run([sys.executable, MODULE, PACKAGE, "--offline", "what is API"], capture_output=True, text=True)
        self.assertEqual(p.returncode, 0)
        self.assertIn("QUICK ANSWER", p.stdout)
        p = subprocess.run([sys.executable, MODULE, PACKAGE, "--offline", "web", "test"], capture_output=True, text=True)
        self.assertEqual(p.returncode, 1)
        self.assertIn("Internet search disabled", p.stdout)
        p = subprocess.run([sys.executable, MODULE, PACKAGE, "--offline"], input="calc 2+2\n/exit\n", capture_output=True, text=True)
        self.assertEqual(p.returncode, 0)
        self.assertIn("HYDRA closed.", p.stdout)

if __name__ == "__main__":
    unittest.main()
