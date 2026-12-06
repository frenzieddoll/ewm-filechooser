;;; ewm-filechooser.el --- Choose files for Wayland applications in EWM -*- lexical-binding: t; -*-

;; Copyright (C) 2026 frenzieddoll

;; Author: frenzieddoll
;; Version: 0.1.0
;; Keywords: convenience files unix
;; Package-Requires: ((emacs "29.1") (filechooser "0.3.0"))

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; File selection for applications running under EWM, the Emacs Wayland
;; manager, through the xdg-desktop-portal backend of filechooser.el.
;;
;; In EWM the applications are Emacs buffers shown in Emacs windows, so a
;; file selection does not need a frame of its own:
;;
;; - The minibuffer of the current frame is used, with the completion UI
;;   the user configured (Vertico, Orderless, ...).
;; - The Dired based selection is shown in the window of the application
;;   that asked for the files, with the list of selected files below it.
;;
;; The selected frame and window are restored when the selection ends, so
;; the keyboard focus goes back to the application.
;;
;; Enable it with:
;;
;;   (ewm-filechooser-mode 1)
;;
;; D-Bus communication and replies to the portal are left to filechooser.el.

;;; Code:

(require 'filechooser)

(declare-function ewm-surface-buffer-p "ewm-surface" (buffer))
(defvar ewm-surface-app)

(unless (boundp 'filechooser-dired-display-function)
  (error "The loaded filechooser lacks `filechooser-dired-display-function'"))

(defgroup ewm-filechooser nil
  "File selection for applications running under EWM."
  :group 'filechooser)

(defcustom ewm-filechooser-ui 'minibuffer
  "User interface used to choose existing files.
With `minibuffer' files are read in the minibuffer; several files are
selected with \\<filechooser-multiple-selection-map>\
\\[filechooser-multiple-continue] and \
\\[filechooser-multiple-finalize-current-selection].  With `dired' they
are marked in Dired, shown in the window of the application.  Names of
files to save are always read in the minibuffer."
  :type '(choice (const :tag "Minibuffer" minibuffer)
                 (const :tag "Dired" dired)))

(defcustom ewm-filechooser-selection-window-height 0.25
  "Height of the window listing the selected files in a Dired selection.
It is a fraction of the height of the application window."
  :type 'float)

;;; Requesting application

(defun ewm-filechooser--surface-buffer-p (buffer)
  "Return non-nil if BUFFER shows an EWM surface."
  (and (fboundp 'ewm-surface-buffer-p)
       (ewm-surface-buffer-p buffer)))

(defun ewm-filechooser--app-match-p (app-id buffer)
  "Return non-nil if the surface in BUFFER may belong to APP-ID.
The portal gives a desktop file id such as \"com.brave.Browser\" while
the surface has the Wayland app_id, often \"brave-browser\", so the
comparison is lenient."
  (let ((surface-app (downcase (or (buffer-local-value 'ewm-surface-app buffer)
                                   "")))
        (app (downcase app-id)))
    (and (not (string-empty-p surface-app))
         (or (string= surface-app app)
             (string-suffix-p (concat "." surface-app) app)
             (string-match-p (regexp-quote (car (last (split-string app "\\."))))
                             surface-app)))))

(defun ewm-filechooser--requester-window ()
  "Return the window showing the application asking for files, or nil.
That is the selected window when it shows an application, which is the
case when the user asked for the file selection there.  Otherwise it is
a window showing an application matching the app id of the request."
  (let ((app-id (and filechooser-current-request
                     (filechooser-request-app-id filechooser-current-request))))
    (cond
     ((ewm-filechooser--surface-buffer-p (window-buffer (selected-window)))
      (selected-window))
     ((and (stringp app-id) (not (string-empty-p app-id)))
      (seq-find (lambda (window)
                  (let ((buf (window-buffer window)))
                    (and (ewm-filechooser--surface-buffer-p buf)
                         (ewm-filechooser--app-match-p app-id buf))))
                (window-list-1 nil 'nomini 'visible))))))

;;; Focus

(defvar ewm-filechooser--target-window nil
  "Window used for the Dired selection of the current request.")

(defun ewm-filechooser--focus-state ()
  "Return the focus state to restore after the selection."
  (list (selected-frame) (selected-window)))

(defun ewm-filechooser--restore-focus (state)
  "Restore the focus STATE from `ewm-filechooser--focus-state'.
The frame or window may have been deleted meanwhile, e.g. along with the
application; then whatever is still alive is selected."
  (pcase-let ((`(,frame ,window) state))
    (cond
     ((window-live-p window)
      (unless (eq (window-frame window) (selected-frame))
        (select-frame-set-input-focus (window-frame window)))
      (select-window window))
     ((frame-live-p frame)
      (unless (eq frame (selected-frame))
        (select-frame-set-input-focus frame))))))

(defun ewm-filechooser--call (function &rest args)
  "Call FUNCTION with ARGS as a file selection in the current EWM frame.
The selected frame and window are restored afterwards, however the
selection ends."
  (let ((state (ewm-filechooser--focus-state))
        (filechooser-use-popup-frame nil)
        (filechooser-dired-display-function #'ewm-filechooser-display-dired)
        (ewm-filechooser--target-window (ewm-filechooser--requester-window)))
    (unwind-protect
        (apply function args)
      ;; A newer request took over the focus: leave it alone.
      (unless (and filechooser-current-request
                   (filechooser-request-superseded filechooser-current-request))
        (ewm-filechooser--restore-focus state)))))

;;; Dired display

(defun ewm-filechooser-display-dired (dired-buffer selection-buffer)
  "Show DIRED-BUFFER in place of the application asking for files.
SELECTION-BUFFER, listing the selected files, is shown below it.  If no
window shows the application, the selected window is used.  Return the
window showing DIRED-BUFFER.  This is meant for
`filechooser-dired-display-function'; the window configuration is
restored by filechooser when the selection ends."
  (let ((window (if (window-live-p ewm-filechooser--target-window)
                    ewm-filechooser--target-window
                  (selected-window))))
    (when (window-minibuffer-p window)
      (setq window (get-largest-window nil nil t)))
    (set-window-dedicated-p window nil)
    (set-window-buffer window dired-buffer)
    (let ((height (max window-min-height
                       (round (* ewm-filechooser-selection-window-height
                                 (window-total-height window))))))
      (condition-case nil
          (set-window-buffer (split-window window (- height) 'below)
                             selection-buffer)
        (error (display-buffer selection-buffer
                               '(display-buffer-pop-up-window
                                 display-buffer-use-some-window)))))
    (select-window window)
    window))

;;; Choosing functions

(defun ewm-filechooser--dired-single (prompt dir filters)
  "Choose a single file with Dired.
PROMPT, DIR and FILTERS are as in `filechooser-with-dired'."
  (let ((files (filechooser-with-dired prompt dir filters)))
    (when (cdr files)
      (message "Only one file can be chosen; using %s"
               (abbreviate-file-name (car files))))
    (car files)))

(defun ewm-filechooser-choose-file (prompt &optional dir filters mustmatch default)
  "Choose a file in EWM.
It is meant for `filechooser-choose-file'; see
`filechooser-read-file-name' for PROMPT, DIR, FILTERS, MUSTMATCH and
DEFAULT.  Existing files (MUSTMATCH non-nil) are chosen with the user
interface in `ewm-filechooser-ui', names of files to save in the
minibuffer."
  (if (and mustmatch (eq ewm-filechooser-ui 'dired))
      (ewm-filechooser--call #'ewm-filechooser--dired-single prompt dir filters)
    (ewm-filechooser--call #'filechooser-read-file-name
                           prompt dir filters mustmatch default)))

(defun ewm-filechooser-choose-files (prompt &optional dir filters)
  "Choose several files in EWM.
It is meant for `filechooser-choose-files'; see
`filechooser-read-file-names' for PROMPT, DIR and FILTERS.  The user
interface is chosen by `ewm-filechooser-ui'."
  (ewm-filechooser--call (if (eq ewm-filechooser-ui 'dired)
                             #'filechooser-with-dired
                           #'filechooser-read-file-names)
                         prompt dir filters))

(defun ewm-filechooser-choose-directory (prompt &optional dir files)
  "Choose a directory to save FILES in, in EWM.
It is meant for `filechooser-choose-directory'; see
`filechooser-save-files' for PROMPT and DIR."
  (ewm-filechooser--call #'filechooser-save-files prompt dir files))

;;; Mode

(defconst ewm-filechooser--settings
  '((filechooser-choose-file . ewm-filechooser-choose-file)
    (filechooser-choose-files . ewm-filechooser-choose-files)
    (filechooser-choose-directory . ewm-filechooser-choose-directory))
  "Variables set by `ewm-filechooser-mode' and their values.")

(defvar ewm-filechooser--saved nil
  "Values of the variables in `ewm-filechooser--settings' before the mode.")

;;;###autoload
(define-minor-mode ewm-filechooser-mode
  "Choose files for Wayland applications inside the current EWM frame.
When enabled, the file selection requested through filechooser.el uses
the minibuffer or Dired in the selected frame instead of a popup frame,
shows the Dired selection in the window of the requesting application
and gives the focus back to it afterwards.  Disabling the mode restores
the previous filechooser settings."
  :global t
  :group 'ewm-filechooser
  (if ewm-filechooser-mode
      (unless ewm-filechooser--saved
        (setq ewm-filechooser--saved
              (mapcar (lambda (cell) (cons (car cell) (symbol-value (car cell))))
                      ewm-filechooser--settings))
        (pcase-dolist (`(,var . ,value) ewm-filechooser--settings)
          (set var value)))
    (pcase-dolist (`(,var . ,value) ewm-filechooser--saved)
      ;; Leave values changed by the user since the mode was enabled.
      (when (eq (symbol-value var) (alist-get var ewm-filechooser--settings))
        (set var value)))
    (setq ewm-filechooser--saved nil)))

(provide 'ewm-filechooser)
;;; ewm-filechooser.el ends here
