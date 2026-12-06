# ewm-filechooser

File selection for Wayland applications running under
[EWM](https://codeberg.org/ezemtsov/ewm), using the xdg-desktop-portal
backend of [filechooser.el](https://codeberg.org/rahguzar/filechooser).

In EWM applications are Emacs buffers shown in Emacs windows, so the file
selection does not need a frame of its own:

- **Minibuffer** (default): files are read in the minibuffer of the current
  frame, with your completion UI (Vertico, Orderless, ...).  Several files:
  `M-TAB` adds the current candidate and continues, `RET` adds it and
  finishes, `M-RET` finishes with the files chosen so far, `M-a` adds every
  candidate.
- **Dired**: the Dired buffer replaces the window of the application that
  asked for files, with the list of selected files below it.  Mark with `m`,
  confirm with `C-c C-c` (the file at point if nothing is marked), cancel
  with `C-c C-k`, toggle filters with `C-c C-f`, pause with `C-c C-s`.  These keys
  only apply to the buffers of the selection; `C-g` stays `keyboard-quit`.

When the selection ends the previously selected frame and window are
selected again, which gives the keyboard focus back to the application.

## Requirements

- filechooser.el with the stabilization changes (branch `ewm-stabilize` of
  the fork): `filechooser-dired-display-function`,
  `filechooser-current-request`, ...
- EWM.  Without it the package still works, it just finds no application
  window.

## Installation

The portal setup is the one of filechooser.el:

`~/.local/share/xdg-desktop-portal/portals/emacs.portal`
```ini
[portal]
DBusName=org.gnu.Emacs.FileChooser
Interfaces=org.freedesktop.impl.portal.FileChooser;
```

`~/.config/xdg-desktop-portal/portals.conf`
```ini
[preferred]
default=gtk
org.freedesktop.impl.portal.FileChooser=emacs
```

`~/.local/share/dbus-1/services/org.gnu.Emacs.FileChooser.service`
```ini
[D-BUS Service]
Name=org.gnu.Emacs.FileChooser
Exec=/usr/bin/emacsclient -s ewm -e "(filechooser-start)"
```

Emacs configuration with leaf:

```elisp
(leaf filechooser
  :load-path "~/path/to/filechooser"       ; the fork
  :require t)

(leaf ewm-filechooser
  :load-path "~/path/to/ewm-filechooser"
  :after filechooser
  :require t
  :custom
  (ewm-filechooser-ui . 'minibuffer)       ; or 'dired
  :config
  (ewm-filechooser-mode 1))
```

`ewm-filechooser-mode` sets `filechooser-choose-file`,
`filechooser-choose-files` and `filechooser-choose-directory`; disabling it
restores the previous values.  Enable it after your own settings of those
variables.  A popup frame is never used while the mode is enabled.

Advice such as a `condition-case` around `filechooser-handle-open-file` is no
longer needed: every request is answered whatever happens during the
selection.

## Options

| Variable | Default | Meaning |
|---|---|---|
| `ewm-filechooser-ui` | `minibuffer` | `minibuffer` or `dired` for choosing existing files |
| `ewm-filechooser-selection-window-height` | `0.25` | Height of the selected-files window in a Dired selection |

## Limitations

- Saving (SaveFile) always uses the minibuffer, also with `dired`.
- With `dired` and a single-file request, only the first marked file is used.
- The application window is the selected window if it shows an application,
  otherwise one whose app_id resembles the app id of the request.  The
  `parent_window` handle of the portal (xdg-foreign) is not mapped to a
  surface, as EWM does not expose that mapping to Lisp.
- Only one selection is active at a time: a new request cancels the one in
  progress.

## Tests

```sh
emacs -Q --batch -L ../filechooser -L . -L tests \
  -l ewm-filechooser-tests -f ert-run-tests-batch-and-exit
```

They run without EWM; surfaces are simulated.
