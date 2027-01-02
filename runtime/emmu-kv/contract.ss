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
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-directory-files host-storage-file-exists? host-storage-file-type host-storage-path-expand))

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
   allowed-csrc-subdirs:         [(List String)]
   allowed-csrc-backends-subdirs:[(List String)]
   allowed-csrc-backend-placeholders:[(List String)]
   allowed-csrc-ss:              [(List String)]
   allowed-csrc-include:         [(List String)]
   allowed-csrc-metal:           [(List String)]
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
  (host-storage-call-with-input-file path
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
  (host-storage-call-with-input-file path
    (lambda (p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln)
            (%string-join-lines (reverse acc))
            (lp (cons (%strip-scheme-comment ln) acc))))))))

(def (%for-each-ss-file (dir : :string) (rel-pfx : :string) proc)
  (when (host-storage-file-exists? dir)
    (for-each
      (lambda (name)
        (let ((full (host-storage-path-expand name dir))
              (rel  (string-append rel-pfx "/" name)))
          (when (host-storage-file-exists? full)
            (cond
              ((eq? (host-storage-file-type full) 'directory)
               (%for-each-ss-file full rel proc))
              ((string-suffix? ".ss" name)
               (proc full rel))))))
      (host-storage-directory-files dir))))

(def (%count-occurrences (hay : :string) (needle : :string))
  (let ((nlen (string-length needle)))
    (if (= nlen 0)
      0
      (let lp ((pos 0) (cnt 0))
        (let ((idx (str-find-sub hay needle pos)))
          (if idx (lp (+ idx nlen) (+ cnt 1)) cnt))))))

(def (%check-dir-allowlist (dir : :string) (rel-pfx : :string) (allowed : :list)
                           (ext-filter : :t) violations)
  (if (not (host-storage-file-exists? dir))
    violations
    (let ((v violations))
      (for-each
        (lambda (name)
          (let ((full (host-storage-path-expand name dir)))
            (when (and (host-storage-file-exists? full)
                       (not (eq? (host-storage-file-type full) 'directory))
                       (or (not ext-filter) (string-suffix? ext-filter name)))
              (unless (member name allowed)
                (set! v (cons (string-append "UNALLOWLISTED_CSRC_FILE: " rel-pfx "/" name) v))))))
        (host-storage-directory-files dir))
      v)))

(def (%check-subdir-allowlist (dir : :string) (rel-pfx : :string) (allowed : :list) violations)
  (if (not (host-storage-file-exists? dir))
    violations
    (let ((v violations))
      (for-each
        (lambda (name)
          (let ((full (host-storage-path-expand name dir)))
            (when (and (host-storage-file-exists? full) (eq? (host-storage-file-type full) 'directory))
              (unless (member name allowed)
                (set! v (cons (string-append "UNALLOWLISTED_CSRC_SUBDIR: " rel-pfx "/" name) v))))))
        (host-storage-directory-files dir))
      v)))

(.def (ActuatorBoundaryPolicy. self [ActuatorBoundaryJson])
  .audit:
   (lambda ((root-dir "."))
     (validate HardwareActuatorBoundaryContract self)
     (let ((violations  '())
           (max-kernels (.@ self metal-dir-max-kernels))
           (max-files   (.@ self metal-dir-max-files))
           (max-ffi     (.@ self max-explicit-ffi-bindings))
           (metal-dir   (host-storage-path-expand "csrc/backends/metal" root-dir)))
       ;; 1. Positive directory & subdirectory allowlists (zero unallowlisted C/H/FFI files or dirs).
       (set! violations (%check-subdir-allowlist (host-storage-path-expand "csrc" root-dir) "csrc"
                                                 (.@ self allowed-csrc-subdirs) violations))
       (set! violations (%check-subdir-allowlist (host-storage-path-expand "csrc/backends" root-dir) "csrc/backends"
                                                 (.@ self allowed-csrc-backends-subdirs) violations))
       (set! violations (%check-dir-allowlist (host-storage-path-expand "csrc" root-dir) "csrc"
                                              (.@ self allowed-csrc-ss) ".ss" violations))
       (set! violations (%check-dir-allowlist (host-storage-path-expand "csrc/include" root-dir) "csrc/include"
                                              (.@ self allowed-csrc-include) #f violations))
       (set! violations (%check-dir-allowlist metal-dir "csrc/backends/metal"
                                              (.@ self allowed-csrc-metal) #f violations))
       (let ((ph-files (.@ self allowed-csrc-backend-placeholders)))
         (for-each
           (lambda (sub)
             (unless (string=? sub "metal")
               (let ((bdir (host-storage-path-expand (string-append "csrc/backends/" sub) root-dir))
                     (bpfx (string-append "csrc/backends/" sub)))
                 (set! violations (%check-subdir-allowlist bdir bpfx '() violations))
                 (set! violations (%check-dir-allowlist bdir bpfx ph-files #f violations)))))
           (.@ self allowed-csrc-backends-subdirs)))
       ;; 2. Monotonic ceiling on explicit FFI bindings across allowlisted `csrc/ffi*.ss`.
       (let ((csrc-dir (host-storage-path-expand "csrc" root-dir))
             (ffi-cnt  0))
         (when (host-storage-file-exists? csrc-dir)
           (for-each
             (lambda (name)
               (when (and (string-prefix? "ffi" name) (string-suffix? ".ss" name))
                 (let ((full (host-storage-path-expand name csrc-dir)))
                   (when (host-storage-file-exists? full)
                     (host-storage-call-with-input-file full
                       (lambda (p)
                         (let lp ()
                           (let ((ln (read-line p)))
                             (unless (eof-object? ln)
                               (let ((cl (%strip-scheme-comment ln)))
                                 (when (and (string-prefix? "    (c-kont-" cl)
                                            (not (str-find-sub cl "(def " 0)))
                                   (set! ffi-cnt (+ ffi-cnt 1))))
                               (lp))))))))))
             (.@ self allowed-csrc-ss)))
         (when (> ffi-cnt max-ffi)
           (set! violations
             (cons (string-append "EXPLICIT_FFI_CAP_EXCEEDED: "
                                  (number->string ffi-cnt) " > " (number->string max-ffi))
                   violations))))
       ;; 3. Metal actuator directory cap & 0 hardcoded `kernel void` shaders.
       (when (host-storage-file-exists? metal-dir)
         (let ((file-count 0) (kern-count 0))
           (for-each
             (lambda (name)
               (let ((full (host-storage-path-expand name metal-dir)))
                 (when (and (host-storage-file-exists? full) (not (eq? (host-storage-file-type full) 'directory)))
                   (set! file-count (+ file-count 1))
                   (let ((nk (%count-occurrences (%read-file-text full) "kernel void")))
                     (when (> nk 0)
                       (set! kern-count (+ kern-count nk))
                       (set! violations
                         (cons (string-append "HARDCODED_C_METAL_SHADER in " name
                                              ": " (number->string nk))
                               violations)))))))
             (host-storage-directory-files metal-dir))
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
           (let ((dir (host-storage-path-expand sub root-dir)))
             (when (host-storage-file-exists? dir)
               (for-each
                 (lambda (name)
                   (let ((full (host-storage-path-expand name dir)))
                     (when (and (host-storage-file-exists? full) (not (eq? (host-storage-file-type full) 'directory)))
                       (when (let has-digit? ((i 0))
                               (and (< i (string-length name))
                                    (let ((ch (string-ref name i)))
                                      (or (and (char>=? ch #\0) (char<=? ch #\9))
                                          (has-digit? (+ i 1))))))
                         (set! violations
                           (cons (string-append "NUMBERED_PIPELINE_FILENAME: " sub "/" name)
                                 violations)))
                       (when (and (not (string=? sub "kernel/tile-pipeline/profiles"))
                                  (str-find-sub (%read-file-text full) "kernel void" 0))
                         (set! violations
                           (cons (string-append "RAW_MSL_STRING_IN_SCHEME_AST: " sub "/" name)
                                 violations))))))
                 (host-storage-directory-files dir)))))
         '("kernel/tile-pipeline/features/graph-ast"
           "kernel/tile-pipeline/features/vpt-shaders"
           "kernel/tile-pipeline/profiles"
           "runtime/wavefront/platforms"
           "runtime/epistemic-collapse/platforms"
           "profiles/platforms/specs"))
       ;; 5. Three Mechanical Anti-C-Escape Hard Boundaries:
       (let ((forb-imps (.@ self forbidden-cpu-cast-imports)))
         (for-each
           (lambda (sub)
             (%for-each-ss-file (host-storage-path-expand sub root-dir) sub
               (lambda (full rel)
                 (let ((txt (%read-code-text-no-comments full)))
                   (for-each
                     (lambda (imp)
                       (when (str-find-sub txt imp 0)
                         (set! violations
                           (cons (string-append "CPU_CAST_ESCAPE: " rel " :: " imp)
                                 violations))))
                     forb-imps)))))
           (.@ self cpu-no-cast-dirs)))
       (let ((forb-ctrl (.@ self forbidden-gpu-control-tokens)))
         (%for-each-ss-file (host-storage-path-expand "kernel/tile-pipeline/features/graph-ast" root-dir) "graph-ast"
           (lambda (full rel)
             (let ((txt (%read-code-text-no-comments full)))
               (for-each
                 (lambda (tok)
                   (when (str-find-sub txt tok 0)
                     (set! violations
                       (cons (string-append "GPU_CONTROL_PLANE_ESCAPE: " rel " :: " tok)
                             violations))))
                 forb-ctrl)))))
       (let ((forb-v (.@ self forbidden-vendor-gpu-tokens)))
         (for-each
           (lambda (rel)
             (let ((full (host-storage-path-expand rel root-dir)))
               (when (host-storage-file-exists? full)
                 (let ((txt (%read-code-text-no-comments full)))
                   (for-each
                     (lambda (vt)
                       (when (str-find-sub txt vt 0)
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
