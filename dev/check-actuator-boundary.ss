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
;;;   2. Monotonic ceiling (`<= 13`) on explicit FFI bindings in `csrc/ffi*.ss`.
;;;   3. Zero hardcoded `kernel void` shaders in `csrc/backends/metal/` (`<= 1` file).
;;;   4. Sole-edge FFI confinement: across ALL 8 pure-Scheme planes (`std/`,
;;;      `profiles/`, `compiler/`, `kernel/`, `models/`, `reasoning/`,
;;;      `runtime/`, `server/`), ZERO `csrc/ffi` imports are permitted except
;;;      the single physical adapter `runtime/substrate-bridge/blind-gpu-device-adapter.ss`.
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
        (allowed-ss       '("build.ss" "ffi-syntax.ss" "ffi-gpu-device.ss"))
        (allowed-inc      '("kont_container_bounds.h" "kont_gpu_device.h"
                            "kont_gpu_dispatch.h" "kont_hotpath_kernels.h"
                            "kont_silicon_concurrency.h"))
        (allowed-metal    '("metal_device_actuator.m"
                            "metal_device_types.h"
                            "metal_shader_cache.h"
                            "metal_mmap_and_buffers.h"))
        (metal-dir        (string-append srcdir "/csrc/backends/metal"))
        (max-ffi          13)
        (leaks            '()))
    ;; 1. Positive `csrc/` directory and file allowlists
    (set! leaks (%check-entries (string-append srcdir "/csrc") "csrc" allowed-subdirs #t #f "UNALLOWLISTED_CSRC_SUBDIR" leaks))
    (set! leaks (%check-entries (string-append srcdir "/csrc/backends") "csrc/backends" allowed-backends #t #f "UNALLOWLISTED_CSRC_SUBDIR" leaks))
    (set! leaks (%check-entries (string-append srcdir "/csrc") "csrc" allowed-ss #f ".ss" "UNALLOWLISTED_CSRC_FILE" leaks))
    (set! leaks (%check-entries (string-append srcdir "/csrc/include") "csrc/include" allowed-inc #f #f "UNALLOWLISTED_CSRC_FILE" leaks))
    (set! leaks (%check-entries metal-dir "csrc/backends/metal" allowed-metal #f #f "UNALLOWLISTED_CSRC_FILE" leaks))
    (for-each
      (lambda (sub)
        (unless (string=? sub "metal")
          (let ((bdir (string-append srcdir "/csrc/backends/" sub))
                (bpfx (string-append "csrc/backends/" sub)))
            (set! leaks (%check-entries bdir bpfx '() #t #f "UNALLOWLISTED_CSRC_SUBDIR" leaks))
            (set! leaks (%check-entries bdir bpfx '("README.org") #f #f "UNALLOWLISTED_CSRC_FILE" leaks)))))
      allowed-backends)
    ;; 2. Monotonic ceiling on explicit FFI bindings across `csrc/ffi*.ss`
    (let ((ffi-cnt 0))
      (for-each
        (lambda (name)
          (when (and (string-prefix? "ffi" name) (string-suffix? ".ss" name))
            (let ((full (string-append srcdir "/csrc/" name)))
              (when (file-exists? full)
                (call-with-input-file full
                  (lambda (p)
                    (let lp ()
                      (let ((ln (read-line p)))
                        (unless (eof-object? ln)
                          (let ((cl (%strip-comment ln)))
                            (when (and (string-prefix? "    (c-kont-" cl)
                                       (not (%sub-contains? cl "(def ")))
                              (set! ffi-cnt (fx+ ffi-cnt 1))))
                          (lp))))))))))
        allowed-ss)
      (when (fx> ffi-cnt max-ffi)
        (set! leaks (cons (string-append "EXPLICIT_FFI_CAP_EXCEEDED: "
                                         (number->string ffi-cnt) " > " (number->string max-ffi))
                          leaks))))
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
    ;; 4. Sole-edge FFI confinement across ALL 8 production planes:
    ;;    only `runtime/substrate-bridge/blind-gpu-device-adapter.ss` may import `csrc/ffi`.
    (let ((ffi-adapter-allowlist '("runtime/substrate-bridge/blind-gpu-device-adapter.ss")))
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
        '("std" "profiles" "compiler" "kernel" "models" "reasoning" "runtime" "server")))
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
