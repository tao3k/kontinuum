;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheme / C-Actuator Architectural Boundary Contract (`runtime/emmu-kv/contract.ss`).
;;;
;;; True POO Prototype Method Inheritance + 3-in-1 `json-proto` Decoder:
;;;   - `ActuatorBoundaryPolicy.` owns `.audit` and `.assert!` as POO prototype methods
;;;     parameterized over `self`'s inherited slots (so stricter child policies override
;;;     ONLY delta slots like `metal-dir-max-files:` via `(.def (Child. @ [ActuatorBoundaryPolicy.]) ...)`
;;;     with ZERO duplicated audit code!).
;;;   - Enforces: 0 Graph-Tree/spec-control leaks in C, 0 hardcoded `kernel void` Metal
;;;     shaders ANYWHERE in `csrc/backends/metal/`, 0 forbidden legacy files/prefixes.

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
   name:                        [String]
   version:                     [Integer]
   pod-plan-bytes:              [Integer]
   max-tree-nodes:              [Integer]
   causal-expert-words:         [Integer]
   metal-dir-max-kernels:       [Integer]
   metal-dir-max-files:         [Integer]
   scheme-owned-planes:         [(List String)]
   c-actuator-allowed-prefixes: [(List String)]
   audited-c-files:             [(List String)]
   forbidden-metal-prefixes:    [(List String)]
   forbidden-c-files:            [(List String)]
   forbidden-c-symbols:          [(List String)]
   cpu-no-cast-dirs:             [(List String)]
   pure-scheme-module-boundaries:
   [(Record
     std:  [(Record forbidden-import-prefix: [String])]
     emmu: [(Record forbidden-import-prefix: [String])])]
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

(def (%str-prefix? (pfx : :string) (s : :string)) => :boolean
  (let ((pl (string-length pfx)))
    (and (fx>= (string-length s) pl)
         (let lp ((i 0))
           (cond
            ((fx>= i pl) #t)
            ((char=? (string-ref s i) (string-ref pfx i)) (lp (fx+ i 1)))
            (else #f))))))

(def (%str-suffix? (sfx : :string) (s : :string)) => :boolean
  (string-suffix? sfx s))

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
              ((%str-suffix? ".ss" name)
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

(.def (ActuatorBoundaryPolicy. self [ActuatorBoundaryJson])
  ;; POO prototype method: audits `root-dir` using `self`'s own inherited policy slots!
  .audit:
   (lambda ((root-dir "."))
     (validate HardwareActuatorBoundaryContract self)
     (let ((violations    '())
           (forb-files    (.@ self forbidden-c-files))
           (forb-prefixes (.@ self forbidden-metal-prefixes))
           (aud-files     (.@ self audited-c-files))
           (forb-syms     (.@ self forbidden-c-symbols))
           (max-kernels   (.@ self metal-dir-max-kernels))
           (max-files     (.@ self metal-dir-max-files))
           (metal-dir     (path-expand "csrc/backends/metal" root-dir)))
       (for-each
         (lambda (rel)
           (when (file-exists? (path-expand rel root-dir))
             (set! violations
               (cons (string-append "FORBIDDEN_C_FILE: " rel) violations))))
         forb-files)
       (for-each
         (lambda (rel)
           (let ((full (path-expand rel root-dir)))
             (when (file-exists? full)
               (let ((txt (%read-file-text full)))
                 (for-each
                   (lambda (sym)
                     (when (%str-find txt sym 0)
                       (set! violations
                         (cons (string-append "C_CONTROL_PLANE_LEAK in " rel ": " sym)
                               violations))))
                   forb-syms)))))
         aud-files)
       (when (file-exists? metal-dir)
         (let ((entries    (directory-files metal-dir))
               (file-count 0)
               (kern-count 0))
           (for-each
             (lambda (name)
               (let ((full (path-expand name metal-dir)))
                 (when (and (file-exists? full)
                            (not (eq? (file-type full) 'directory)))
                   (set! file-count (+ file-count 1))
                   (for-each
                     (lambda (pfx)
                       (when (%str-prefix? pfx name)
                         (set! violations
                           (cons (string-append "FORBIDDEN_METAL_PREFIX: " name)
                                 violations))))
                     forb-prefixes)
                   (let* ((txt (%read-file-text full))
                          (nk  (%count-occurrences txt "kernel void")))
                     (when (> nk 0)
                       (set! kern-count (+ kern-count nk))
                       (set! violations
                         (cons (string-append "HARDCODED_C_METAL_SHADER in " name
                                              ": " (number->string nk))
                               violations)))))))
             entries)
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
       ;; 4. Pure c-ast + Semantic Naming gate:
       ;;    - ZERO raw `"kernel void"` MSL strings in Scheme graph-ast / vpt-shaders
       ;;    - ZERO hardcoded numeric split/device names (`0-9`) in pipeline filenames!
       (for-each
         (lambda (sub)
           (let ((dir (path-expand sub root-dir)))
             (when (file-exists? dir)
               (for-each
                 (lambda (name)
                   (let ((full (path-expand name dir)))
                     (when (and (file-exists? full)
                                (not (eq? (file-type full) 'directory)))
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
       ;; 5. Three Mechanical Anti-C-Escape Hard Boundaries (ADR-0158):
       ;;    Rule 1 (CPU_CAST_ESCAPE): zero c-ast/gpu-dsl imports in CPU control-plane dirs.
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
       ;;    Rule 2 (GPU_CONTROL_PLANE_ESCAPE): zero spec/control-plane policy tokens in GPU ASTs.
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
       ;;    Rule 3 (VENDOR_SYNTAX_IN_PORTABLE_IR): zero raw vendor GPU tokens in portable Tile IR.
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
         (error "SCHEME/C ACTUATOR BOUNDARY CONTRACT VIOLATION (Quint INV-15/16)" vs))
       #t)))

(def (actuator-boundary-override (base-proto : :t) (json-str : :string))
  (.+ base-proto (json-proto-text HardwareActuatorBoundaryContract json-str)))

(def (audit-c-scheme-boundary (root-dir : :string := "."))
  (.call ActuatorBoundaryPolicy. .audit root-dir))

(def (assert-c-scheme-boundary! (root-dir : :string := "."))
  (.call ActuatorBoundaryPolicy. .assert! root-dir))
