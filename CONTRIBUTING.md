# Contributing

Thanks for helping. Bug reports, new scenes and fixes are all welcome.

## Reporting a bug

Open an issue with your macOS version, Atoll version (Settings › About), what you expected and what happened. For layout bugs, a screenshot with Settings › Advanced › Show Icon Outlines on helps a lot. Report security problems privately instead; see [SECURITY.md](SECURITY.md).

## Making a change

1. Build and run the app as described in the [README](README.md#build-from-source).
2. Keep pure logic in `Atoll/Core` with a test in `AtollTests`. Recorded Finder replies live in `AtollTests/Fixtures`; add one when a bug depends on a particular desktop.
3. Run `swift test` and a Debug build before opening a pull request. CI runs both.
4. Write commit messages as [Conventional Commits](https://www.conventionalcommits.org): `feat(themes): add tide pools`, `fix(render): …`.

For the website in `web/`, see [web/README.md](web/README.md); `vp run check` there is what CI gates on.

## Scenes

A scene is one JSON file in `Atoll/Themes/`. Plate colours must keep 4.5:1 contrast against white, because Finder draws icon labels in white. Attach a render of the new scene (`--render`, see the README) to the pull request.

## License

By contributing you agree that your work is released under the [MIT License](LICENSE).
