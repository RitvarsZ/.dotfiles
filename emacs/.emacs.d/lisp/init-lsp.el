;;; init-lsp.el --- LSP setup -*- lexical-binding: t; -*-

;; lsp: bigger reads from language servers (default 4k is too small)
(setq read-process-output-max (* 1024 1024))
(setq gc-cons-threshold (* 100 1024 1024))

;; in-buffer completion popup (like nvim-cmp)
(use-package corfu
  :ensure t
  :custom
  (corfu-auto t)            ; pop up while typing
  (corfu-auto-prefix 2)
  :init
  (global-corfu-mode 1))

;; PHP: built-in tree-sitter mode (Emacs 30+)
;; grammars: M-x php-ts-mode-install-parsers (once; only defined after php-ts-mode loads)
;; color variables and full `use' paths as one token each, $this as a keyword (like PhpStorm)
(defun my/php-uniform-font-lock ()
  (setq-local treesit-font-lock-settings
              (append treesit-font-lock-settings
                      (treesit-font-lock-rules
                       :language 'php
                       :feature 'uniform
                       :override t
                       '((variable_name) @font-lock-variable-name-face)
                       :language 'php
                       :feature 'this
                       :override t)))
  (treesit-font-lock-recompute-features '(uniform this)))

(use-package php-ts-mode
  :ensure nil
  :mode "\\.php\\'"
  :hook (php-ts-mode . my/php-uniform-font-lock))

;; pint on save, only in projects with a pint.json (like conform's require_cwd)
(use-package apheleia
  :ensure t
  :hook (php-ts-mode . (lambda ()
                         (when (locate-dominating-file default-directory "pint.json")
                           (apheleia-mode))))
  :config
  (setf (alist-get 'pint apheleia-formatters)
        '((expand-file-name "vendor/bin/pint" (locate-dominating-file default-directory "pint.json"))
          "--config" (expand-file-name "pint.json" (locate-dominating-file default-directory "pint.json"))
          inplace))
  (setf (alist-get 'php-ts-mode apheleia-mode-alist) 'pint))

;; TypeScript: built-in tree-sitter modes; grammars installed on first .ts/.tsx open
;; (:config, not :init: the grammar recipes are only registered once the mode loads)
(use-package typescript-ts-mode
  :ensure nil
  :mode (("\\.[cm]?ts\\'" . typescript-ts-mode)
         ("\\.tsx\\'"     . tsx-ts-mode))
  :config
  (dolist (lang '(typescript tsx))
    (unless (treesit-language-available-p lang)
      (treesit-install-language-grammar lang))))

(use-package yaml-ts-mode
  :ensure nil
  :mode "\\.ya?ml\\'"
  :config
  (unless (treesit-language-available-p 'yaml)
    (treesit-install-language-grammar 'yaml)))

;; Vue: web-mode highlights template/script/style in one buffer;
;; own derived mode so only .vue (not every html file) starts LSP
(use-package web-mode
  :ensure t
  :config
  (define-derived-mode my/vue-mode web-mode "Vue")
  (add-to-list 'auto-mode-alist '("\\.vue\\'" . my/vue-mode)))

;; lsp-mode expands snippet completions (emmet's are all snippets) through
;; yasnippet; TAB then jumps between the placeholders
(use-package yasnippet
  :ensure t
  :hook (lsp-mode . yas-minor-mode))

(use-package lsp-mode
  :ensure t
  :commands (lsp lsp-deferred)
  :init
  (setq lsp-keymap-prefix "C-c l")
  :custom
  (lsp-completion-provider :none)          ; let corfu show completions
  (lsp-headerline-breadcrumb-enable nil)   ; less noise
  (lsp-enable-on-type-formatting nil)      ; else volar reformats on every newline, ; and }
  (lsp-enable-indentation nil)             ; else indent-region (yasnippet/emmet) formats via every server and merges their edits
  (lsp-javascript-format-enable nil)       ; eslint owns js/ts style
  (lsp-typescript-format-enable nil)
  (lsp-eslint-format nil)                  ; eslint's "format" applies its fixes; fix-all on save already does
  (lsp-eslint-auto-fix-on-save t)          ; makes the server offer source.fixAll.eslint
  :hook
  ((php-ts-mode . lsp-deferred)
   (html-mode . lsp-deferred)              ; also runs in mhtml-mode
   (my/vue-mode . lsp-deferred)
   (typescript-ts-mode . lsp-deferred)
   (js-mode . lsp-deferred)                ; not `javascript-mode': that's an alias, its hook never runs
   (tsx-ts-mode . lsp-deferred)
   (yaml-ts-mode . lsp-deferred)
   (lsp-mode . lsp-enable-which-key-integration))
  :config
  ;; Emacs 31 flymake disables backends in buffers outside `trusted-content'; this one only relays server diagnostics
  (put 'lsp-diagnostics--flymake-backend 'flymake-always-safe t)
  ;; don't file-watch composer deps (still indexed, they just aren't watched)
  (add-to-list 'lsp-file-watch-ignored-directories "[/\\\\]vendor\\'")
  ;; formatter tabSize comes from this alist by exact major-mode, else standard-indent (4)
  (add-to-list 'lsp--formatting-indent-alist '(my/vue-mode . web-mode-code-indent-offset))
  ;; lsp-eslint-fix-all asks every server for code actions and waits for all;
  ;; ts-ls/volar sometimes stall until lsp-response-timeout, so ask eslint alone
  (defun my/lsp-eslint-fix-all-before-save ()
    (when-let* ((workspace (lsp-find-workspace 'eslint (buffer-file-name))))
      (with-lsp-workspace workspace
        (lsp-eslint-fix-all))))
  (add-hook 'lsp-mode-hook
            (lambda () (add-hook 'before-save-hook #'my/lsp-eslint-fix-all-before-save nil t)))
  ;; TypeScript 7 (native rewrite) ships no tsserver, which ts-ls needs; pin to 6
  (with-eval-after-load 'lsp-javascript
    (lsp-dependency 'typescript
                    '(:system "tsserver")
                    '(:npm :package "typescript" :path "tsserver" :version "^6")))
  ;; Emmet as completions (ul>li*3 shows up in corfu); olrtg's server, not the
  ;; built-in client's older emmet-ls, and for .vue too
  (add-to-list 'lsp-disabled-clients 'emmet-ls)
  (lsp-dependency 'emmet-language-server
                  '(:system "emmet-language-server")
                  '(:npm :package "@olrtg/emmet-language-server"
                         :path "emmet-language-server"))
  (lsp-register-client
   (make-lsp-client
    :new-connection (lsp-stdio-connection
                     (lambda ()
                       (list (lsp-package-path 'emmet-language-server) "--stdio")))
    :activation-fn (lsp-activate-on "html" "vue")
    :priority -1
    :add-on? t
    :multi-root t
    :server-id 'emmet-language-server
    :download-server-fn (lambda (_client callback error-callback _update?)
                          (lsp-package-ensure 'emmet-language-server
                                              callback error-callback))))
  ;; install servers if missing (like :ensure t for packages)
  ;; Vue = volar (add-on) + ts-ls with the @vue/typescript-plugin; the plugin path
  ;; is resolved when lsp-volar loads, so restart Emacs once after first install
  (dolist (server '(iph                    ; intelephense
                    ts-ls                  ; typescript-language-server
                    html-ls                ; vscode-html-language-server
                    emmet-language-server
                    eslint                 ; vscode-eslint; stays idle without a project eslint
                    yamlls                 ; yaml-language-server
                    vue-semantic-server))  ; @vue/language-server
    (lsp-ensure-server server)))

;; popup docs; only on demand via SPC d (closes when the cursor moves)
(use-package lsp-ui
  :ensure t
  :after lsp-mode
  :custom
  (lsp-ui-doc-enable t)               ; no auto hover popups
  (lsp-ui-doc-show-with-cursor nil)
  (lsp-ui-doc-show-with-mouse nil)
  (lsp-ui-doc-position 'at-point)
  (lsp-ui-sideline-enable nil))         ; no inline diagnostics/code actions noise

(provide 'init-lsp)
;;; init-lsp.el ends here
