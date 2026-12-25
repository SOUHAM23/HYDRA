# Publishing HYDRA to PyPI

The proposed distribution name is `hydra-terminal-search`; the terminal command is still `hydra`.
PyPI's JSON API returned HTTP 404 for the proposed name when checked, but availability may change before upload.
The exact name `hydra` is already occupied.

This is a ready-to-publish source project. It is not yet a public PyPI release.

## Publish using your own PyPI account

1. Create or sign in to your account at https://pypi.org/account/register/ and enable two-factor authentication.
2. In your account settings, create an API token for the initial project upload. Keep the token private; never paste it into chat or commit it.
3. Open a terminal in the release project. Install the publishing tools:

   ```sh
   python -m pip install build twine
   ```

4. If the prebuilt archives are already in `dist/`, skip rebuilding; otherwise run:

   ```sh
   python -m build
   ```

5. Check and upload:

   ```sh
   python -m twine check dist/*
   python -m twine upload dist/*
   ```

   For shells that do not expand wildcards, Twine accepts the two explicit file paths.
   Use username `__token__` if prompted and enter your PyPI token when asked for the password.
   For future releases, use a project-scoped token or configure Trusted Publishing.
   If uploading fails because the name was taken, choose another available distribution name
   in pyproject.toml and rebuild. Do not upload under a name you do not own.

6. After PyPI confirms publication, any computer with supported Python and network access can install:

   ```sh
   python -m pip install hydra-terminal-search
   hydra
   ```

See https://packaging.python.org/en/latest/tutorials/packaging-projects/ for official packaging help.
