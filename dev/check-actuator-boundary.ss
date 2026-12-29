;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Minimal Build-Time FFI / C-Actuator Boundary Guard
;;; (`dev/check-actuator-boundary.ss`, invoked by root `build.ss`).
;;;
;;; Strictly separates the pure-Scheme control plane from the blind C/FFI
;;; hardware actuator layer (`csrc/`):
;;;   1. Positive allowlists for `csrc/`, `csrc/include/`, and `csrc/backends/`.
;;;   2. Independent monotonic FFI ceilings: `<= 13` GPU (`ffi-gpu-device.ss`),
;;;      `<= 7` Interconnect (`ffi-interconnect.ss`), and `<= 22` Formal Proof
;;;      Microkernel (`ffi-proof-kernel.ss`), zero `.c` files.
;;;   3. Zero hardcoded `kernel void` shaders in `csrc/backends/metal/` (`<= 1` file)
;;;      and zero protocol/mutex/gossip logic in `kont_interconnect_actuator.h` /
;;;      `kont_proof_kernel_actuator.h`.
;;;   4. Tri-blind-edge FFI confinement: across ALL 9 pure-Scheme planes (`std/`,
;;;      `profiles/`, `compiler/`, `kernel/`, `models/`, `reasoning/`,
;;;      `runtime/`, `router/`, `server/`), ZERO `csrc/ffi` imports are permitted except
;;;      the three symmetric blind substrate adapters:
;;;        - `runtime/substrate-actuators/blind-gpu-device-adapter.ss`
;;;        - `runtime/substrate-actuators/blind-interconnect-adapter.ss`
;;;        - `runtime/substrate-actuators/blind-proof-kernel-adapter.ss`
;;;   5. Zero umbrella `csrc/ffi` or build-time `shader-bundle*` imports in server specs.

(export assert-pure-scheme-control-plane-boundary!
        assert-no-server-umbrella-ffi-imports!)

(def (%sub-contains? (hay : :string) (needle : :string)) => :boolean
  (and (fx> (string-length needle) 0)
       (if (string-contains hay needle) #t #f)))

(def (%strip-comment (ln : :string)) => :string
  (if (not (string-index ln #\;))
    ln
    (let ((n (string-length ln)))
      (let lp ((i 0) (in-s? #f) (esc? #f))
        (cond
          ((fx= i n) ln)
          (in-s?
           (let ((ch (string-ref ln i)))
             (cond (esc? (lp (fx+ i 1) #t #f))
                   ((char=? ch #\\) (lp (fx+ i 1) #t #t))
                   ((char=? ch #\") (lp (fx+ i 1) #f #f))
                   (else (lp (fx+ i 1) #t #f)))))
          ((char=? (string-ref ln i) #\") (lp (fx+ i 1) #t #f))
          ((char=? (string-ref ln i) #\;) (substring ln 0 i))
          (else (lp (fx+ i 1) #f #f)))))))

(def (%for-each-ss (dir : :string) (rel-pfx : :string) proc)
  (when (and (file-exists? dir) (eq? (file-type dir) 'directory))
    (for-each
      (lambda (name)
        (let ((full (string-append dir "/" name))
              (rel  (string-append rel-pfx "/" name)))
          (when (file-exists? full)
            (cond
              ((eq? (file-type full) 'directory) (%for-each-ss full rel proc))
              ((string-suffix? ".ss" name) (proc full rel))))))
      (directory-files dir))))

(def (%check-entries (dir : :string) (rel-pfx : :string) (allowed : :list)
                     (dirs-only? : :boolean) (ext : :t) (tag : :string) leaks)
  (if (not (and (file-exists? dir) (eq? (file-type dir) 'directory)))
    leaks
    (let ((acc leaks))
      (for-each
        (lambda (name)
          (let ((full (string-append dir "/" name)))
            (when (file-exists? full)
              (let ((is-dir? (eq? (file-type full) 'directory)))
                (when (if dirs-only?
                        is-dir?
                        (and (not is-dir?) (or (not ext) (string-suffix? ext name))))
                  (unless (member name allowed)
                    (set! acc (cons (string-append tag ": " rel-pfx "/" name) acc))))))))
        (directory-files dir))
      acc)))

(def (assert-pure-scheme-control-plane-boundary! (srcdir : :string)) => :void
  (let ((allowed-subdirs  '("backends" "include"))
        (allowed-backends '("metal" "cuda" "ascend" "rocm" "vulkan"))
        (allowed-ss       '("build.ss" "ffi-syntax.ss" "ffi-gpu-device.ss"
                            "ffi-interconnect.ss" "ffi-proof-kernel.ss"))
        (allowed-inc      '("kont_container_bounds.h" "kont_gpu_device.h"
                            "kont_gpu_dispatch.h" "kont_hotpath_kernels.h"
                            "kont_interconnect_actuator.h"
                            "kont_proof_kernel_actuator.h"
                            "kont_silicon_concurrency.h"))
        (allowed-metal    '("metal_device_actuator.m"
                            "metal_device_types.h"
                            "metal_shader_cache.h"
                            "metal_mmap_and_buffers.h"))
        (allowed-cuda     '("README.org"
                            "cuda_device_actuator.cc"
                            "cuda_device_types.h"
                            "cuda_nvrtc_and_buffers.h"))
        (metal-dir        (string-append srcdir "/csrc/backends/metal"))
        (cuda-dir         (string-append srcdir "/csrc/backends/cuda"))
        (max-gpu-ffi      13)
        (max-ic-ffi       7)
        (max-pk-ffi       22)
        (leaks            '()))
    ;; 1. Positive `csrc/` directory and file allowlists
    (set! leaks (%check-entries (string-append srcdir "/csrc") "csrc" allowed-subdirs #t #f "UNALLOWLISTED_CSRC_SUBDIR" leaks))
    (set! leaks (%check-entries (string-append srcdir "/csrc/backends") "csrc/backends" allowed-backends #t #f "UNALLOWLISTED_CSRC_SUBDIR" leaks))
    (set! leaks (%check-entries (string-append srcdir "/csrc") "csrc" allowed-ss #f ".ss" "UNALLOWLISTED_CSRC_FILE" leaks))
    (set! leaks (%check-entries (string-append srcdir "/csrc/include") "csrc/include" allowed-inc #f #f "UNALLOWLISTED_CSRC_FILE" leaks))
    (set! leaks (%check-entries metal-dir "csrc/backends/metal" allowed-metal #f #f "UNALLOWLISTED_CSRC_FILE" leaks))
    (set! leaks (%check-entries cuda-dir  "csrc/backends/cuda"  allowed-cuda  #f #f "UNALLOWLISTED_CSRC_FILE" leaks))
    (for-each
      (lambda (sub)
        (unless (or (string=? sub "metal") (string=? sub "cuda"))
          (let ((bdir (string-append srcdir "/csrc/backends/" sub))
                (bpfx (string-append "csrc/backends/" sub)))
            (set! leaks (%check-entries bdir bpfx '() #t #f "UNALLOWLISTED_CSRC_SUBDIR" leaks))
            (set! leaks (%check-entries bdir bpfx '("README.org") #f #f "UNALLOWLISTED_CSRC_FILE" leaks)))))
      allowed-backends)
    ;; 2. Independent monotonic ceilings on explicit FFI bindings across `csrc/ffi*.ss`
    (let ((count-ffi
            (lambda (fname)
              (let ((full (string-append srcdir "/csrc/" fname))
                    (cnt  0))
                (when (file-exists? full)
                  (call-with-input-file full
                    (lambda (p)
                      (let lp ()
                        (let ((ln (read-line p)))
                          (unless (eof-object? ln)
                            (let ((cl (%strip-comment ln)))
                              (when (and (string-prefix? "    (c-kont-" cl)
                                         (not (%sub-contains? cl "(def ")))
                                (set! cnt (fx+ cnt 1))))
                            (lp)))))))
                cnt))))
      (let ((gpu-cnt (count-ffi "ffi-gpu-device.ss"))
            (ic-cnt  (count-ffi "ffi-interconnect.ss"))
            (pk-cnt  (count-ffi "ffi-proof-kernel.ss")))
        (when (fx> gpu-cnt max-gpu-ffi)
          (set! leaks (cons (string-append "EXPLICIT_GPU_FFI_CAP_EXCEEDED: "
                                           (number->string gpu-cnt) " > " (number->string max-gpu-ffi))
                            leaks)))
        (when (fx> ic-cnt max-ic-ffi)
          (set! leaks (cons (string-append "EXPLICIT_INTERCONNECT_FFI_CAP_EXCEEDED: "
                                           (number->string ic-cnt) " > " (number->string max-ic-ffi))
                            leaks)))
        (when (fx> pk-cnt max-pk-ffi)
          (set! leaks (cons (string-append "EXPLICIT_PROOF_KERNEL_FFI_CAP_EXCEEDED: "
                                           (number->string pk-cnt) " > " (number->string max-pk-ffi))
                            leaks)))))
    ;; 2b. Blind interconnect & proof-kernel C11 header purity: zero OS mutexes.
    (for-each
      (lambda (hname tag)
        (let ((hp (string-append srcdir "/csrc/include/" hname)))
          (when (file-exists? hp)
            (call-with-input-file hp
              (lambda (p)
                (let lp ()
                  (let ((ln (read-line p)))
                    (unless (eof-object? ln)
                      (when (%sub-contains? ln "pthread_mutex")
                        (set! leaks (cons (string-append tag ": " hname) leaks)))
                      (lp)))))))))
      '("kont_interconnect_actuator.h" "kont_proof_kernel_actuator.h")
      '("INTERCONNECT_HEADER_OS_MUTEX" "PROOF_KERNEL_HEADER_OS_MUTEX"))
    ;; 3. Metal actuator: <= 1 `.m` TU, <= 4 modular files (< 800L each),
    ;;    zero hardcoded `kernel void` shaders, and zero hidden C/GCD `dispatch_apply`.
    (when (and (file-exists? metal-dir) (eq? (file-type metal-dir) 'directory))
      (let ((n-files 0) (n-m-files 0))
        (for-each
          (lambda (name)
            (let ((full (string-append metal-dir "/" name)))
              (when (and (file-exists? full) (not (eq? (file-type full) 'directory)))
                (set! n-files (fx+ n-files 1))
                (when (string-suffix? ".m" name)
                  (set! n-m-files (fx+ n-m-files 1)))
                (call-with-input-file full
                  (lambda (p)
                    (let lp ((n-lines 0))
                      (let ((ln (read-line p)))
                        (if (eof-object? ln)
                          (when (fx> n-lines 800)
                            (set! leaks (cons (string-append "METAL_FILE_LINE_CAP_EXCEEDED: " name " (" (number->string n-lines) " > 800)") leaks)))
                          (begin
                            (when (%sub-contains? ln "kernel void")
                              (set! leaks (cons (string-append "HARDCODED_C_SHADER: " name) leaks)))
                            (when (%sub-contains? ln "dispatch_apply(")
                              (set! leaks (cons (string-append "HIDDEN_C_GCD_POOL: " name) leaks)))
                            (lp (fx+ n-lines 1)))))))))))
          (directory-files metal-dir))
        (when (fx> n-m-files 1)
          (set! leaks (cons (string-append "METAL_M_TU_CAP_EXCEEDED: "
                                           (number->string n-m-files) " > 1")
                            leaks)))
        (when (fx> n-files 4)
          (set! leaks (cons (string-append "METAL_DIR_FILE_CAP_EXCEEDED: "
                                           (number->string n-files) " > 4")
                            leaks)))))
    ;; 3b. CUDA actuator: <= 1 `.cc` TU, <= 4 modular files (< 800L each),
    ;;     zero `.c` files, and zero hardcoded `kernel void` / `__global__ void` shaders.
    (when (and (file-exists? cuda-dir) (eq? (file-type cuda-dir) 'directory))
      (let ((n-files 0) (n-cc-files 0)
            (gkw (string-append "__global__" " " "void")))
        (for-each
          (lambda (name)
            (let ((full (string-append cuda-dir "/" name)))
              (when (and (file-exists? full) (not (eq? (file-type full) 'directory)))
                (set! n-files (fx+ n-files 1))
                (when (string-suffix? ".cc" name)
                  (set! n-cc-files (fx+ n-cc-files 1)))
                (call-with-input-file full
                  (lambda (p)
                    (let lp ((n-lines 0))
                      (let ((ln (read-line p)))
                        (if (eof-object? ln)
                          (when (fx> n-lines 800)
                            (set! leaks (cons (string-append "CUDA_FILE_LINE_CAP_EXCEEDED: " name " (" (number->string n-lines) " > 800)") leaks)))
                          (begin
                            (when (or (%sub-contains? ln "kernel void")
                                      (%sub-contains? ln gkw))
                              (set! leaks (cons (string-append "HARDCODED_CUDA_SHADER: " name) leaks)))
                            (lp (fx+ n-lines 1)))))))))))
          (directory-files cuda-dir))
        (when (fx> n-cc-files 1)
          (set! leaks (cons (string-append "CUDA_CC_TU_CAP_EXCEEDED: "
                                           (number->string n-cc-files) " > 1")
                            leaks)))
        (when (fx> n-files 4)
          (set! leaks (cons (string-append "CUDA_DIR_FILE_CAP_EXCEEDED: "
                                           (number->string n-files) " > 4")
                            leaks)))))
    ;; 4. Tri-blind-edge FFI confinement across ALL 8 production planes:
    ;;    only the three symmetric `runtime/substrate-actuators/` adapters may import `csrc/ffi`.
    (let ((ffi-adapter-allowlist '("runtime/substrate-actuators/blind-gpu-device-adapter.ss"
                                   "runtime/substrate-actuators/blind-interconnect-adapter.ss"
                                   "runtime/substrate-actuators/blind-proof-kernel-adapter.ss")))
      (for-each
        (lambda (plane)
          (%for-each-ss (string-append srcdir "/" plane) plane
            (lambda (full rel)
              (unless (member rel ffi-adapter-allowlist)
                (call-with-input-file full
                  (lambda (p)
                    (let lp ()
                      (let ((ln (read-line p)))
                        (unless (eof-object? ln)
                          (let ((cl (%strip-comment ln)))
                            (when (and (%sub-contains? cl ":tao3k/kontinuum/csrc/ffi")
                                       (not (%sub-contains? cl "\"")))
                              (set! leaks (cons (string-append "FFI_BOUNDARY_VIOLATION: " rel) leaks))))
                          (lp))))))))))
        '("std" "profiles" "compiler" "kernel" "models" "reasoning" "runtime" "router" "server")))
    ;; 4b. Topological plane layering: lower pure-Scheme planes must never import upward.
    (let ((forbidden-upward
            '(("std"       . ("profiles" "compiler" "kernel" "models" "reasoning" "runtime" "router" "server"))
              ("compiler"  . ("models" "reasoning" "runtime" "router" "server"))
              ("kernel"    . ("models" "reasoning" "runtime" "router" "server"))
              ("profiles"  . ("models" "reasoning" "runtime" "router" "server"))
              ("reasoning" . ("runtime" "router" "server"))
              ("models"    . ("router" "server"))
              ("runtime"   . ("router" "server"))
              ("router"    . ("server")))))
      (for-each
        (lambda (plane)
          (let ((up-entry (assoc plane forbidden-upward)))
            (when up-entry
              (%for-each-ss (string-append srcdir "/" plane) plane
                (lambda (full rel)
                  (call-with-input-file full
                    (lambda (p)
                      (let lp ()
                        (let ((ln (read-line p)))
                          (unless (eof-object? ln)
                            (let ((cl (%strip-comment ln)))
                              (for-each
                                (lambda (up)
                                  (let ((pat (string-append ":tao3k/kontinuum/" up "/")))
                                    (when (and (%sub-contains? cl pat)
                                               (not (%sub-contains? cl "\"")))
                                      (set! leaks (cons (string-append "UPWARD_LAYER_IMPORT(" plane "->" up "): " rel) leaks)))))
                                (cdr up-entry)))
                            (lp)))))))))))
        '("std" "profiles" "compiler" "kernel" "models" "reasoning" "runtime" "router" "server")))
    ;; 4c. Positive `Server` Yuanxu 4-module boundary: `server/` hosts ONLY
    ;;     `wire`, `actor-protocol`, `scheduler-plane`, and `http-plane`.
    (set! leaks
      (%check-entries (string-append srcdir "/server") "server"
                      '("actor-protocol" "http-plane" "scheduler-plane" "wire")
                      #t #f "UNALLOWLISTED_SERVER_MODULE" leaks))
    ;; 5. Anti-Hardcoding Checklist & Core Ownership Guard (`Theorems 112, 117`):
    ;;    mechanically audits BOTH `memory-bench/` AND core `org-gql-context`
    ;;    epistemic/projector modules against:
    ;;      (a) site/widget/workflow micro-hacks,
    ;;      (b) dataset topic-group partition maps,
    ;;      (c) domain-noun normalization dictionaries,
    ;;      (d) benchmark sentence templates,
    ;;      (e) cognitive parser/DReD files inside `memory-bench/`,
    ;;      (f) `> 800`-LOC file bloat.
    (let ((mb-dir (string-append srcdir "/runtime/inference-context/features/memory-bench"))
          (core-org-dir (string-append srcdir "/runtime/inference-context/features/org-gql-context"))
          (mb-forbidden '("lmev2-workflow-compressor"
                          "set ascending direction"
                          "set descending direction"
                          "combobox 'sort by'"
                          "knowledge search"
                          "site_servicenow"
                          "site_shopping_admin"
                          "site_reddit_forum"
                          "site_shopping_storefront"
                          "team & coordination"
                          "code quality & engineering standards"
                          "release & branching process"
                          "infrastructure, deployment & operations"
                          "health, diet & appointments"
                          "personal, home & lifestyle"
                          "food allergy"
                          "health condition"
                          "workout facility"
                          "incident runbook"
                          "dockerfile"
                          "team lead"
                          "standup format"
                          "sleep schedule"
                          "lactose"
                          "favorite restaurant"
                          "got married"
                          "left my job"
                          "recently diagnosed"
                          "treated and resolved"
                          "just moved to "
                          "moved our deployment"
                          "just migrated to"
                          "just accepted a new position"
                          "i have a food allergy"
                          "i take a medication"
                          "logs drain to "
                          "for escalations, contact"
                          "this is for my "
                          "assigned it; if "))
          (mb-forbidden-cog '("blind-epistemic-clause-parser.ss"
                              "blind-epistemic-dred-ingestor.ss"
                              "epistemic-clause-parser.ss"))
          (core-nl-forbidden '(" changed to "
                               " switched to "
                               " updated to "
                               " replaced with "
                               " is now "
                               " are now "
                               "depends on "
                               "determined by "
                               "caused by "
                               "from your memory"
                               "forget that"
                               " usually "
                               " typically "
                               " generally "
                               "word for word"
                               " will switch to "
                               " will change to "))
          (core-org-display-forbidden '("(display \"* "
                                        "(display \"** "
                                        "(display \"*** "
                                        "(display \":properties:"
                                        "(display \"#+"
                                        "(display \"\\n* "
                                        "(display \"\\n** "))
          (core-epistemic-files '("epistemic-dred-ledger.ss"
                                  "org-babel-gql-eval.ss"
                                  "org-gql-delta-ast-parser.ss"
                                  "star-causal-org-kv-projector.ss"))
          (saw-star-proj? #f)
          (saw-core-dred? #f))
      (when (and (file-exists? mb-dir) (eq? (file-type mb-dir) 'directory))
        (for-each
          (lambda (cname)
            (when (file-exists? (string-append mb-dir "/" cname))
              (set! leaks (cons (string-append "MEMORY_BENCH_COGNITIVE_MODULE_VIOLATION: runtime/inference-context/features/memory-bench/" cname) leaks))))
          mb-forbidden-cog)
        (when (file-exists? (string-append core-org-dir "/epistemic-clause-parser.ss"))
          (set! leaks (cons "CORE_FORBIDDEN_NL_PARSER_MODULE: runtime/inference-context/features/org-gql-context/epistemic-clause-parser.ss" leaks)))
        (%for-each-ss mb-dir "runtime/inference-context/features/memory-bench"
          (lambda (full rel)
            (call-with-input-file full
              (lambda (p)
                (let lp ((lno 1))
                  (let ((ln (read-line p)))
                    (if (eof-object? ln)
                      (when (fx> (fx- lno 1) 800)
                        (set! leaks (cons (string-append "MEMORY_BENCH_LOC_EXCEEDED: " rel " (" (number->string (fx- lno 1)) " > 800)") leaks)))
                      (let ((low (string-downcase ln)))
                        (when (string-suffix? "/kontinuum-memory-system.ss" rel)
                          (when (%sub-contains? low "star-causal-org-kv-projector")
                            (set! saw-star-proj? #t))
                          (when (%sub-contains? low "epistemic-dred-ledger")
                            (set! saw-core-dred? #t))
                          (for-each
                            (lambda (pat)
                              (when (%sub-contains? low pat)
                                (set! leaks (cons (string-append "CORE_NL_HARDCODE_VIOLATION(" pat "): " rel ":" (number->string lno)) leaks))))
                            core-nl-forbidden))
                        (for-each
                          (lambda (pat)
                            (when (%sub-contains? low pat)
                              (set! leaks (cons (string-append "MEMORY_BENCH_HARDCODE_VIOLATION(" pat "): " rel ":" (number->string lno)) leaks))))
                          mb-forbidden)
                        (lp (fx+ lno 1))))))))))
        (for-each
          (lambda (cname)
            (let ((full (string-append core-org-dir "/" cname))
                  (rel  (string-append "runtime/inference-context/features/org-gql-context/" cname)))
              (when (file-exists? full)
                (call-with-input-file full
                  (lambda (p)
                    (let lp ((lno 1))
                      (let ((ln (read-line p)))
                        (if (eof-object? ln)
                          (when (fx> (fx- lno 1) 800)
                            (set! leaks (cons (string-append "CORE_EPISTEMIC_LOC_EXCEEDED: " rel " (" (number->string (fx- lno 1)) " > 800)") leaks)))
                          (let ((low (string-downcase ln)))
                            (for-each
                              (lambda (pat)
                                (when (%sub-contains? low pat)
                                  (set! leaks (cons (string-append "CORE_EPISTEMIC_HARDCODE_VIOLATION(" pat "): " rel ":" (number->string lno)) leaks))))
                              (append mb-forbidden core-nl-forbidden core-org-display-forbidden))
                            (lp (fx+ lno 1)))))))))))
          core-epistemic-files)
        (unless saw-star-proj?
          (set! leaks (cons "MEMORY_BENCH_CORE_DELEGATION_MISSING: kontinuum-memory-system.ss must delegate to star-causal-org-kv-projector" leaks)))
        (unless saw-core-dred?
          (set! leaks (cons "MEMORY_BENCH_CORE_EPISTEMIC_OWNERSHIP_MISSING: kontinuum-memory-system.ss must delegate to epistemic-dred-ledger" leaks)))))
    (unless (null? leaks)
      (error "BUILD CONTRACT VIOLATION: FFI/C-Actuator Boundary breached!"
             (reverse leaks))))
  (void))

(def (assert-no-server-umbrella-ffi-imports! (raw-spec : :list)) => :void
  (let ((mods (filter-map (lambda (e)
                            (cond ((string? e) e)
                                  ((and (pair? e) (memq (car e) '(gxc gxc:))
                                        (pair? (cdr e)) (string? (cadr e)))
                                   (cadr e))
                                  (else #f)))
                          raw-spec)))
    (when (member "csrc/ffi" mods)
      (error "BUILD CONTRACT VIOLATION: Server build spec MUST NOT import umbrella :tao3k/kontinuum/csrc/ffi"))
    (let ((leaks (filter (lambda (m)
                           (or (string-prefix? "kernel/tile-pipeline/shader-bundle" m)
                               (string-prefix? "kernel/tile-pipeline/features/shader-bundles/" m)))
                         mods)))
      (unless (null? leaks)
        (error "BUILD CONTRACT VIOLATION: Server build spec MUST NOT pull build-time shader-bundle modules"
               leaks)))))
