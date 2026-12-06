;;; ewm-filechooser-tests.el --- Tests for ewm-filechooser -*- lexical-binding: t; -*-

;;; Commentary:
;; Run without EWM:
;;   emacs -Q --batch -L PATH-TO-FILECHOOSER -L . -L tests \
;;     -l ewm-filechooser-tests -f ert-run-tests-batch-and-exit
;; EWM surfaces are simulated by buffers with a local `ewm-surface-id'.

;;; Code:
(require 'ert)
(require 'ewm-filechooser)

(defvar-local ewm-surface-id nil)
(defvar-local ewm-surface-app nil)

(defmacro ewm-filechooser-tests--with-surfaces (&rest body)
  "Run BODY with `ewm-surface-buffer-p' simulated and one window."
  (declare (indent 0))
  `(save-window-excursion
     (cl-letf (((symbol-function 'ewm-surface-buffer-p)
                (lambda (buffer) (buffer-local-value 'ewm-surface-id buffer))))
       (delete-other-windows)
       (let ((bufs nil))
         (unwind-protect
             (cl-flet ((surface (app)
                         (let ((buf (generate-new-buffer (format "*ewm:%s*" app))))
                           (push buf bufs)
                           (with-current-buffer buf
                             (setq ewm-surface-id (length bufs)
                                   ewm-surface-app app))
                           buf)))
               ,@body)
           (mapc #'kill-buffer bufs))))))

(defun ewm-filechooser-tests--request (app-id)
  "Return a request made by APP-ID."
  (filechooser--request-make :method "OpenFile" :handle "/r" :app-id app-id
                             :parent-window "wayland:abc"))

(ert-deftest ewm-filechooser-requester-is-selected-surface ()
  "The selected window is used when it shows an application."
  (ewm-filechooser-tests--with-surfaces
    (let ((brave (surface "brave-browser")))
      (switch-to-buffer brave)
      (let ((other (split-window)))
        (set-window-buffer other (get-buffer-create "*scratch*"))
        (let ((filechooser-current-request (ewm-filechooser-tests--request "")))
          (should (eq (ewm-filechooser--requester-window) (selected-window))))))))

(ert-deftest ewm-filechooser-requester-by-app-id ()
  "Otherwise a window showing a matching application is used."
  (ewm-filechooser-tests--with-surfaces
    (let ((firefox (surface "firefox"))
          (brave (surface "brave-browser")))
      (switch-to-buffer (get-buffer-create "*scratch*"))
      (let ((w1 (split-window)) (w2 (split-window)))
        (set-window-buffer w1 firefox)
        (set-window-buffer w2 brave)
        (let ((filechooser-current-request
               (ewm-filechooser-tests--request "com.brave.Browser")))
          (should (eq (ewm-filechooser--requester-window) w2)))
        (let ((filechooser-current-request
               (ewm-filechooser-tests--request "org.mozilla.firefox")))
          (should (eq (ewm-filechooser--requester-window) w1)))
        (let ((filechooser-current-request
               (ewm-filechooser-tests--request "org.gnome.Unknown")))
          (should-not (ewm-filechooser--requester-window)))))))

(ert-deftest ewm-filechooser-dired-replaces-app-window ()
  "The Dired selection replaces the application window, no frame is made."
  (ewm-filechooser-tests--with-surfaces
    (let* ((brave (surface "brave-browser"))
           (frames (frame-list))
           (dir (file-name-as-directory (make-temp-file "ewm-fc-" t))))
      (unwind-protect
          (progn
            (switch-to-buffer brave)
            (let ((app-window (selected-window))
                  (filechooser-filters nil)
                  (inhibit-message t)
                  (ewm-filechooser-ui 'dired))
              (write-region "" nil (expand-file-name "a.txt" dir))
              (cl-letf (((symbol-function 'recursive-edit)
                         (lambda ()
                           (let ((session filechooser--dired-session))
                             (should (eq (filechooser--dired-session-window session)
                                         app-window))
                             (with-current-buffer (window-buffer app-window)
                               (should (derived-mode-p 'dired-mode)))
                             (should (eq (window-buffer (window-in-direction
                                                         'below app-window))
                                         (filechooser--dired-session-selection-buffer
                                          session)))
                             (should (equal (frame-list) frames))
                             (dired-goto-file (expand-file-name "a.txt" dir))
                             (filechooser-dired-confirm)))))
                (should (equal (ewm-filechooser-choose-files "Pick: " dir nil)
                               (list (expand-file-name "a.txt" dir)))))
              ;; The application is shown again and selected.
              (should (eq (window-buffer app-window) brave))
              (should (eq (selected-window) app-window))
              (should (one-window-p))))
        (delete-directory dir t)))))

(ert-deftest ewm-filechooser-focus-restored-after-quit ()
  "The window selected before the selection is selected again after a quit."
  (ewm-filechooser-tests--with-surfaces
    (let ((brave (surface "brave-browser")))
      (switch-to-buffer brave)
      (let ((app-window (selected-window))
            (other (split-window)))
        (cl-letf (((symbol-function 'filechooser-read-file-name)
                   (lambda (&rest _)
                     (select-window other)
                     (signal 'quit nil))))
          (should (condition-case nil
                      (ewm-filechooser-choose-file "File: " nil nil t)
                    (quit t))))
        (should (eq (selected-window) app-window))))))

(ert-deftest ewm-filechooser-focus-survives-deleted-window ()
  "A deleted application window does not break the restoration."
  (ewm-filechooser-tests--with-surfaces
    (let ((brave (surface "brave-browser")))
      (switch-to-buffer (get-buffer-create "*scratch*"))
      (let ((app-window (split-window)))
        (set-window-buffer app-window brave)
        (select-window app-window)
        (cl-letf (((symbol-function 'filechooser-read-file-name)
                   (lambda (&rest _) (delete-window app-window) "/tmp/x")))
          (should (equal (ewm-filechooser-choose-file "File: " nil nil t)
                         "/tmp/x")))
        (should (window-live-p (selected-window)))))))

(ert-deftest ewm-filechooser-superseded-keeps-focus ()
  "A superseded request does not take the focus back."
  (ewm-filechooser-tests--with-surfaces
    (let* ((brave (surface "brave-browser"))
           (request (ewm-filechooser-tests--request "")))
      (switch-to-buffer brave)
      (let ((other (split-window)))
        (cl-letf (((symbol-function 'filechooser-read-file-name)
                   (lambda (&rest _)
                     (setf (filechooser-request-superseded request) t)
                     (select-window other)
                     nil)))
          (let ((filechooser-current-request request))
            (ewm-filechooser-choose-file "File: " nil nil t)))
        (should (eq (selected-window) other))))))

(ert-deftest ewm-filechooser-ui-dispatch ()
  "`ewm-filechooser-ui' chooses the user interface."
  (let (called)
    (cl-letf (((symbol-function 'filechooser-read-file-names)
               (lambda (&rest _) (push 'minibuffer called) nil))
              ((symbol-function 'filechooser-with-dired)
               (lambda (&rest _) (push 'dired called) nil))
              ((symbol-function 'filechooser-read-file-name)
               (lambda (&rest _) (push 'read-file-name called) nil)))
      (let ((ewm-filechooser-ui 'minibuffer))
        (ewm-filechooser-choose-files "P: "))
      (let ((ewm-filechooser-ui 'dired))
        (ewm-filechooser-choose-files "P: ")
        (ewm-filechooser-choose-file "P: " nil nil t)
        ;; Saving always uses the minibuffer.
        (ewm-filechooser-choose-file "P: " nil nil nil "new.txt")))
    (should (equal (nreverse called)
                   '(minibuffer dired dired read-file-name)))))

(ert-deftest ewm-filechooser-mode-toggle ()
  "Disabling the mode restores the previous filechooser settings."
  (let ((filechooser-choose-file #'filechooser-read-file-name)
        (filechooser-choose-files #'filechooser-with-dired)
        (filechooser-choose-directory #'filechooser-save-files)
        (ewm-filechooser--saved nil)
        (ewm-filechooser-mode nil))
    (ewm-filechooser-mode 1)
    (should (eq filechooser-choose-file #'ewm-filechooser-choose-file))
    (should (eq filechooser-choose-files #'ewm-filechooser-choose-files))
    ;; Enabling twice does not lose the saved values.
    (ewm-filechooser-mode 1)
    (ewm-filechooser-mode -1)
    (should (eq filechooser-choose-file #'filechooser-read-file-name))
    (should (eq filechooser-choose-files #'filechooser-with-dired))
    (should (eq filechooser-choose-directory #'filechooser-save-files))
    (should-not ewm-filechooser--saved)))

(provide 'ewm-filechooser-tests)
;;; ewm-filechooser-tests.el ends here
