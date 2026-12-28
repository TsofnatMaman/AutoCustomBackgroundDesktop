import contextlib
import io
import runpy
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from PIL import Image

SCRIPT = str(Path(__file__).resolve().parents[1] / "scripts" / "generate_event_images.py")


class GenerateEventImagesTests(unittest.TestCase):
    def test_draws_every_picture_into_the_folder_of_its_event(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with mock.patch.object(sys, "argv", [SCRIPT, directory]), contextlib.redirect_stdout(io.StringIO()):
                pictures = runpy.run_path(SCRIPT)["PICTURES"]
                self.assertEqual(list(root.iterdir()), [], "it draws only when it is run")
                runpy.run_path(SCRIPT, run_name="__main__")

            wanted = {f"{folder}/{name}" for folder, made in pictures.items() for name, _ in made}
            files = {path.relative_to(root).as_posix() for path in root.rglob("*.*")}
            self.assertEqual(files, wanted | {"aseret-yemei-teshuva/README.txt"})
            for name in wanted:
                with Image.open(root / name) as picture:
                    self.assertEqual(picture.size, (1920, 1080), name)
