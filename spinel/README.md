# Building Redmine with Spinel (experiment)

This directory holds what the experiment of building Redmine with
[Spinel](https://github.com/matz/spinel) through
[roundhouse](https://github.com/roundhouse-rb/roundhouse) needs beside
Redmine's own code.

## Patched roundhouse

`roundhouse-patches/` holds fixes of roundhouse that the experiment needs.
They are applied in the order of their names:

1. `0001-erb-text-interpolation.patch`: keeps `#{` in ERB template text as
   text.
2. `0002-block-filter-halt.patch`: halts the filter chain after a block
   filter that responds through a method it calls. Without it, the converted
   app runs an action after `require_sudo_mode` has rendered the sudo form,
   so the sudo mode must not be enabled.
3. `0003-sti-subclass-query-types.patch`: types a query on an STI subclass
   (`User.find`, `User.active`) as the subclass.
4. `0004-op-assign-or-attribute.patch`: types `recv.attr ||= value` as the
   attribute or the value.
5. `0005-action-text-pending-removals.patch`: drops the signature of
   `ActionText::Fragment`'s `@pending_removals` from the runtime, which Spinel
   refuses as contradicted by the rows the program gives it.

They are not part of the Dev Container image, which installs roundhouse as it
is. To use the patched roundhouse, put `spinel/bin` at the head of `PATH`:

```sh
export PATH="$PWD/spinel/bin:$PATH"
roundhouse check --continue .
```

`spinel/bin/roundhouse` builds roundhouse with the patches on its first run
(about 15 minutes, with `spinel/build-roundhouse`), and runs the built binary.
The build is cached under `${XDG_CACHE_HOME:-$HOME/.cache}/redmine-spinel`,
keyed by the roundhouse commit and the patches, so it runs again only when
either changes. roundhouse is checked out at the commit that
`.devcontainer/Dockerfile` installs; keep `ROUNDHOUSE_COMMIT` in
`build-roundhouse` in step with it.

## Patched Spinel

`spinel-patches/` holds fixes of Spinel that the experiment needs, applied in
the order of their names:

1. `0001-rbs-seed-taint-hash-index.patch`: looks the names of the RBS seed
   taint up through a hash table. Its linear search made the step quadratic:
   Redmine's project spent more than 55 minutes there, and less than 5 minutes
   with the fix.
2. `0002-ie-table-key-scope-name-index.patch`: looks the reader methods of an
   instance_exec table up through an index of the scopes' names, in place of
   walking every scope.
3. `0003-ie-local-table-key-memo.patch`: keeps the answers of the outermost
   local lookups of the instance_exec analysis, which walked the whole program
   for each. With 0002, the step that held Redmine's project for hours ends in
   about 30 minutes.

`spinel/bin/spin` and `spinel/bin/spinel` run Spinel with the patches,
building and installing it on their first run (about 6 minutes, with
`spinel/build-spinel`) under `${XDG_CACHE_HOME:-$HOME/.cache}/redmine-spinel`,
keyed by the Spinel commit and the patches, as for roundhouse. Spinel is
checked out at the commit that `.devcontainer/Dockerfile` installs; keep
`SPINEL_COMMIT` in `build-spinel` in step with it.

## Converting and building

`spinel/build` converts the committed Redmine with the patched roundhouse and
builds the converted project with `spin`, in `tmp/spinel`:

```sh
spinel/build            # convert and build
spinel/build convert    # convert only (about 25 minutes)
spinel/build compile    # build the converted project only
```

It also fixes what roundhouse emits for a gem and Redmine's code cannot fix
(see `patch_output`).
