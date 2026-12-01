from pathlib import Path
import runpy
import sys
import unittest

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPTS))
probe = runpy.run_path(str(SCRIPTS / "check-context.py"))


class ContextPromptTests(unittest.TestCase):
    def test_sizes_prompt_and_keeps_needle_before_filler(self):
        def tokenize(text):
            return len(text.split())

        for window in (131072, 262144):
            with self.subTest(window=window):
                prompt = probe["fit_prompt"](window, tokenize)
                self.assertLessEqual(abs(tokenize(prompt) - (window - 1024)), 128)
                self.assertIn(probe["NEEDLE"], prompt.splitlines()[0])
                self.assertEqual(prompt.count(probe["NEEDLE"]), 1)
                self.assertTrue(prompt.endswith(probe["SUFFIX"]))

    def test_rejects_an_unusable_tokenizer(self):
        with self.assertRaisesRegex(ValueError, "could not build a prompt"):
            probe["fit_prompt"](4096, lambda text: 0)
