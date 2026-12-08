;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Positive-Allowlist Scheme / Hardware-Actuator Boundary Contract
;;; (`runtime/emmu-kv/contract.ss`, ADR-0191).
;;;
;;; Enforces ONLY what is positively allowed to exist in `csrc/` (no legacy
;;; deleted-file graveyards), plus 0 hardcoded Metal shaders and the 3
;;; mechanical Anti-C-Escape boundaries via POO prototype inheritance.

(import (only-in :clan/poo/object .def .@ .call .+)
        (only-in :clan/poo/type define-type Record String List validate)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  HardwareActuatorBoundaryContract
  ActuatorBoundaryPolicy.
  actuator-boundary-override
  audit-c-scheme-boundary
  assert-c-scheme-boundary!)

(define-type HardwareActuatorBoundaryContract
  (Record
   name:                         [String]
   version:                      [Integer]
   metal-dir-max-kernels:        [Integer]
   metal-dir-max-files:          [Integer]
   max-explicit-ffi-bindings:    [Integer]
   allowed-csrc-ss:              [(List String)]
   allowed-csrc-include:         [(List String)]
   allowed-csrc-core:            [(List String)]
   allowed-csrc-verify:          [(List String)]
   cpu-no-cast-dirs:             [(List String)]
   forbidden-cpu-cast-imports:   [(List String)]
   governed-portable-tile-files: [(List String)]
   forbidden-vendor-gpu-tokens:  [(List String)]
   forbidden-gpu-control-tokens: [(List String)]))

(def ActuatorBoundaryJson
  (json-proto HardwareActuatorBoundaryContract "./actuator-boundary.json"))

(def (%string-join-lines lines)
  (let ((out (open-output-string)))
    (for-each (lambda (s) (display s out) (newline out)) lines)
    (get-output-string out)))

(def (%read-file-text (path : :string))
  (call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln)
            (%string-join-lines (reverse acc))
            (lp (cons ln acc))))))))

(def (%strip-scheme-comment (ln : :string))
  (let ((n (string-length ln)))
    (let lp ((i 0) (in-s? #f) (esc? #f))
      (cond
        ((= i n) ln)
        (in-s?
         (let ((ch (string-ref ln i)))
           (cond (esc? (lp (+ i 1) #t #f))
                 ((char=? ch #\\) (lp (+ i 1) #t #t))
                 ((char=? ch #\") (lp (+ i 1) #f #f))
                 (else (lp (+ i 1) #t #f)))))
        ((char=? (string-ref ln i) #\") (lp (+ i 1) #t #f))
        ((char=? (string-ref ln i) #\;) (substring ln 0 i))
        (else (lp (+ i 1) #f #f))))))

(def (%read-code-text-no-comments (path : :string))
  (call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln)
            (%string-join-lines (reverse acc))
            (lp (cons (%strip-scheme-comment ln) acc))))))))

(def (%for-each-ss-file (dir : :string) (rel-pfx : :string) proc)
  (when (file-exists? dir)
    (for-each
      (lambda (name)
        (let ((full (path-expand name dir))
              (rel  (string-append rel-pfx "/" name)))
          (when (file-exists? full)
            (cond
              ((eq? (file-type full) 'directory)
               (%for-each-ss-file full rel proc))
              ((string-suffix? ".ss" name)
               (proc full rel))))))
      (directory-files dir))))

(def (%str-find (hay : :string) (needle : :string) (start : :fixnum := 0))
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (if (or (fx= nlen 0) (fx< start 0) (fx> (fx+ start nlen) hlen))
      #f
      (let ((lim (fx- hlen nlen))
            (c0  (string-ref needle 0)))
        (let lp ((i start))
          (cond
           ((fx> i lim) #f)
           ((and (char=? (string-ref hay i) c0)
                 (let chk ((j 1))
                   (cond
                    ((fx>= j nlen) #t)
                    ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                     (chk (fx+ j 1)))
                    (else #f))))
            i)
           (else (lp (fx+ i 1)))))))))

(def (%count-occurrences (hay : :string) (needle : :string))
  (let ((nlen (string-length needle)))
    (if (= nlen 0)
      0
      (let lp ((pos 0) (cnt 0))
        (let ((idx (%str-find hay needle pos)))
          (if idx (lp (+ idx nlen) (+ cnt 1)) cnt))))))

(def (%check-dir-allowlist (dir : :string) (rel-pfx : :string) (allowed : :list)
                           (ext-filter : :t) violations)
  (if (not (file-exists? dir))
    violations
    (let ((v violations))
      (for-each
        (lambda (name)
          (let ((full (path-expand name dir)))
            (when (and (file-exists? full)
                       (not (eq? (file-type full) 'directory))
                       (or (not ext-filter) (string-suffix? ext-filter name)))
              (unless (member name allowed)
                (set! v (cons (string-append "UNALLOWLISTED_CSRC_FILE: " rel-pfx "/" name) v))))))
        (directory-files dir))
      v)))

(.def (ActuatorBoundaryPolicy. self [ActuatorBoundaryJson])
  .audit:
   (lambda ((root-dir "."))
     (validate HardwareActuatorBoundaryContract self)
     (let ((violations  '())
           (max-kernels (.@ self metal-dir-max-kernels))
           (max-files   (.@ self metal-dir-max-files))
           (max-ffi     (.@ self max-explicit-ffi-bindings))
           (metal-dir   (path-expand "csrc/backends/metal" root-dir)))
       ;; 1. Positive directory allowlists (zero unallowlisted C/H/FFI files).
       (set! violations (%check-dir-allowlist (path-expand "csrc" root-dir) "csrc"
                                              (.@ self allowed-csrc-ss) ".ss" violations))
       (set! violations (%check-dir-allowlist (path-expand "csrc/include" root-dir) "csrc/include"
                                              (.@ self allowed-csrc-include) #f violations))
       (set! violations (%check-dir-allowlist (path-expand "csrc/core" root-dir) "csrc/core"
                                              (.@ self allowed-csrc-core) #f violations))
       (set! violations (%check-dir-allowlist (path-expand "csrc/verify" root-dir) "csrc/verify"
                                              (.@ self allowed-csrc-verify) #f violations))
       ;; 2. Monotonic ceiling on explicit FFI bindings across allowlisted `csrc/ffi*.ss`.
       (let ((csrc-dir (path-expand "csrc" root-dir))
             (ffi-cnt  0))
         (when (file-exists? csrc-dir)
           (for-each
             (lambda (name)
               (when (and (string-prefix? "ffi" name) (string-suffix? ".ss" name))
                 (let ((full (path-expand name csrc-dir)))
                   (when (file-exists? full)
                     (call-with-input-file full
                       (lambda (p)
                         (let lp ()
                           (let ((ln (read-line p)))
                             (unless (eof-object? ln)
                               (let ((cl (%strip-scheme-comment ln)))
                                 (when (and (string-prefix? "    (c-kont-" cl)
                                            (not (%str-find cl "(def " 0)))
                                   (set! ffi-cnt (+ ffi-cnt 1))))
                               (lp))))))))))
             (.@ self allowed-csrc-ss)))
         (when (> ffi-cnt max-ffi)
           (set! violations
             (cons (string-append "EXPLICIT_FFI_CAP_EXCEEDED: "
                                  (number->string ffi-cnt) " > " (number->string max-ffi))
                   violations))))
       ;; 3. Metal actuator directory cap & 0 hardcoded `kernel void` shaders.
       (when (file-exists? metal-dir)
         (let ((file-count 0) (kern-count 0))
           (for-each
             (lambda (name)
               (let ((full (path-expand name metal-dir)))
                 (when (and (file-exists? full) (not (eq? (file-type full) 'directory)))
                   (set! file-count (+ file-count 1))
                   (let ((nk (%count-occurrences (%read-file-text full) "kernel void")))
                     (when (> nk 0)
                       (set! kern-count (+ kern-count nk))
                       (set! violations
                         (cons (string-append "HARDCODED_C_METAL_SHADER in " name
                                              ": " (number->string nk))
                               violations)))))))
             (directory-files metal-dir))
           (when (> kern-count max-kernels)
             (set! violations
               (cons (string-append "METAL_DIR_KERNEL_CAP_EXCEEDED: "
                                    (number->string kern-count) " > " (number->string max-kernels))
                     violations)))
           (when (> file-count max-files)
             (set! violations
               (cons (string-append "METAL_DIR_FILE_CAP_EXCEEDED: "
                                    (number->string file-count) " > " (number->string max-files))
                     violations)))))
       ;; 4. Pure c-ast + semantic naming gate.
       (for-each
         (lambda (sub)
           (let ((dir (path-expand sub root-dir)))
             (when (file-exists? dir)
               (for-each
                 (lambda (name)
                   (let ((full (path-expand name dir)))
                     (when (and (file-exists? full) (not (eq? (file-type full) 'directory)))
                       (when (let has-digit? ((i 0))
                               (and (< i (string-length name))
                                    (let ((ch (string-ref name i)))
                                      (or (and (char>=? ch #\0) (char<=? ch #\9))
                                          (has-digit? (+ i 1))))))
                         (set! violations
                           (cons (string-append "NUMBERED_PIPELINE_FILENAME: " sub "/" name)
                                 violations)))
                       (when (and (not (string=? sub "kernel/tile-pipeline/profiles"))
                                  (%str-find (%read-file-text full) "kernel void" 0))
                         (set! violations
                           (cons (string-append "RAW_MSL_STRING_IN_SCHEME_AST: " sub "/" name)
                                 violations))))))
                 (directory-files dir)))))
         '("kernel/tile-pipeline/graph-ast"
           "kernel/tile-pipeline/vpt-shaders"
           "kernel/tile-pipeline/profiles"
           "runtime/decode/platforms"))
       ;; 5. Three Mechanical Anti-C-Escape Hard Boundaries:
       (let ((forb-imps (.@ self forbidden-cpu-cast-imports)))
         (for-each
           (lambda (sub)
             (%for-each-ss-file (path-expand sub root-dir) sub
               (lambda (full rel)
                 (let ((txt (%read-code-text-no-comments full)))
                   (for-each
                     (lambda (imp)
                       (when (%str-find txt imp 0)
                         (set! violations
                           (cons (string-append "CPU_CAST_ESCAPE: " rel " :: " imp)
                                 violations))))
                     forb-imps)))))
           (.@ self cpu-no-cast-dirs)))
       (let ((forb-ctrl (.@ self forbidden-gpu-control-tokens)))
         (%for-each-ss-file (path-expand "kernel/tile-pipeline/graph-ast" root-dir) "graph-ast"
           (lambda (full rel)
             (let ((txt (%read-code-text-no-comments full)))
               (for-each
                 (lambda (tok)
                   (when (%str-find txt tok 0)
                     (set! violations
                       (cons (string-append "GPU_CONTROL_PLANE_ESCAPE: " rel " :: " tok)
                             violations))))
                 forb-ctrl)))))
       (let ((forb-v (.@ self forbidden-vendor-gpu-tokens)))
         (for-each
           (lambda (rel)
             (let ((full (path-expand rel root-dir)))
               (when (file-exists? full)
                 (let ((txt (%read-code-text-no-comments full)))
                   (for-each
                     (lambda (vt)
                       (when (%str-find txt vt 0)
                         (set! violations
                           (cons (string-append "VENDOR_SYNTAX_IN_PORTABLE_IR: " rel " :: " vt)
                                 violations))))
                     forb-v)))))
           (.@ self governed-portable-tile-files)))
       (reverse violations)))

  .assert!:
   (lambda ((root-dir "."))
     (let ((vs (.call self .audit root-dir)))
       (unless (null? vs)
         (error "SCHEME/C ACTUATOR BOUNDARY CONTRACT VIOLATION" vs))
       #t)))

(def (actuator-boundary-override (base-proto : :t) (json-str : :string))
  (.+ base-proto (json-proto-text HardwareActuatorBoundaryContract json-str)))

(def (audit-c-scheme-boundary (root-dir : :string := "."))
  (.call ActuatorBoundaryPolicy. .audit root-dir))

(def (assert-c-scheme-boundary! (root-dir : :string := "."))
  (.call ActuatorBoundaryPolicy. .assert! root-dir))
