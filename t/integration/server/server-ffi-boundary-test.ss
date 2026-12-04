;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lever E Architectural Regression Guard (`server-ffi-boundary-test.ss`):
;;;   Fail-closed enforcement preventing any `server/**/*.ss` or
;;;   `bin/kontinuum-serve.ss` module from re-introducing the umbrella
;;;   `:tao3k/kontinuum/csrc/ffi` import fanout, capping per-domain FFI fanout,
;;;   and verifying `-MMD` header dependency tracking + `serve-dev` build gates.

(import :std/test)
(export server-ffi-boundary-test)

(def (%strip-comment (line : :string)) => :string
  (let ((n (string-length line)))
    (let lp ((i 0) (in-str? #f) (esc? #f))
      (cond
       ((>= i n) line)
       (esc? (lp (+ i 1) in-str? #f))
       ((and in-str? (char=? (string-ref line i) #\\)) (lp (+ i 1) #t #t))
       ((char=? (string-ref line i) #\") (lp (+ i 1) (not in-str?) #f))
       ((and (not in-str?) (char=? (string-ref line i) #\;)) (substring line 0 i))
       (else (lp (+ i 1) in-str? #f))))))

(def (%file-has-exact-import? (path : :string) (mod : :string)) => :boolean
  (let ((mlen (string-length mod)))
    (call-with-input-file path
      (lambda (p)
        (let lp ()
          (let ((ln (read-line p)))
            (if (eof-object? ln)
              #f
              (let* ((code (%strip-comment ln))
                     (len  (string-length code)))
                (let scan ((i 0))
                  (if (> (+ i mlen) len)
                    (lp)
                    (if (and (string=? (substring code i (+ i mlen)) mod)
                             (or (= (+ i mlen) len)
                                 (let ((ch (string-ref code (+ i mlen))))
                                   (or (char-whitespace? ch) (char=? ch #\))))))
                      #t
                      (scan (+ i 1)))))))))))))

(def (%collect-ss (dir : :string)) => :list
  (let lp ((xs (directory-files dir)) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((name (car xs))
             (full (string-append dir "/" name)))
        (cond
         ((eq? (file-type full) 'directory)
          (lp (cdr xs) (append (reverse (%collect-ss full)) acc)))
         ((and (> (string-length name) 3)
               (string=? (substring name (- (string-length name) 3) (string-length name)) ".ss"))
          (lp (cdr xs) (cons full acc)))
         (else (lp (cdr xs) acc)))))))

(def (%count-importers (files : :list) (mod : :string)) => :fixnum
  (length (filter (lambda (f) (%file-has-exact-import? f mod)) files)))

(def server-ffi-boundary-test
  (test-suite "Lever E: Server Domain-Scoped FFI Boundary & Fast Build Infrastructure"
    (test-case "Zero server/**/*.ss, bin/kontinuum-serve.ss, or transitive server-lib core files import umbrella :tao3k/kontinuum/csrc/ffi"
      (let* ((srv-files (%collect-ss "server"))
             (all-files (append '("bin/kontinuum-serve.ss"
                                  "runtime/evolution/engine.ss"
                                  "compiler/contract-decoder/dfa-compiler.ss")
                                srv-files))
             (offenders (filter (lambda (f) (%file-has-exact-import? f ":tao3k/kontinuum/csrc/ffi"))
                                all-files)))
        (check (> (length srv-files) 40) => #t)
        (check offenders => '())
        ;; Domain FFI fanout budgets (preventing future umbrella re-coupling):
        (check (<= (%count-importers srv-files ":tao3k/kontinuum/csrc/ffi-platform") 3) => #t)
        (check (<= (%count-importers srv-files ":tao3k/kontinuum/csrc/ffi-verify") 6) => #t)
        (check (<= (%count-importers srv-files ":tao3k/kontinuum/csrc/ffi-looped") 25) => #t)))

    (test-case "Build driver & Justfile enforce fail-closed umbrella FFI guard, dirty-closure pre-filter, -MMD per-file deps, CAS .o cache & serve-dev"
      (let ((drv   (call-with-input-file "dev/build-smp-serve.ss" (lambda (p) (read-line p #f))))
            (bjust (call-with-input-file "dev/just/build.just"    (lambda (p) (read-line p #f))))
            (sjust (call-with-input-file "dev/just/serve.just"    (lambda (p) (read-line p #f)))))
        (check (not (not (string-contains drv "assert-no-server-umbrella-ffi-imports!"))) => #t)
        (check (not (not (string-contains drv "%compute-dirty-modules"))) => #t)
        (check (not (not (string-contains bjust "-MMD -MF"))) => #t)
        (check (not (not (string-contains bjust ".cache/cc-obj"))) => #t)
        (check (not (not (string-contains sjust "serve-dev"))) => #t)))))
