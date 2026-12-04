;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware-Agnostic Pure Immutable KernelProfile Core
;;; (`profiles/inference-profiles/kernel-profile.ss`):
;;;   Zero mutable registries, zero imperative loaders (POO-lowered AOT descriptor core).
;;;   Defines `staged-kernel-spec`, `kernel-profile-desc`, and functional delta
;;;   composition (`overlay-kernel-profile`), mirroring POO `(.def (... @ [KernelProfile.]))`
;;;   inheritance for AOT True-SMP `kontinuum-serve`.

(import "./profile-records.ss")

(export (struct-out staged-kernel-spec)
        (struct-out kernel-profile-desc)
        overlay-kernel-profile
        kernel-profile-digest-fnv64
        +kernel-profile-portable-cpu+)

(defstruct staged-kernel-spec
  ((op-key      : :symbol)   ;; synthesizer key in `server/kernel-staging.ss`
   (dim-role    : :symbol)   ;; 'hidden | 'head | 'n-heads
   (dim-align   : :fixnum)   ;; required divisibility of resolved dim (>= 1)
   (min-dim     : :fixnum)   ;; minimum resolved dim (>= 1)
   (bm          : :fixnum)   ;; batch tile width (1 | 4 | 8)
   (promotable? : :boolean)  ;; #t => subprocess 0-ULP qualification + atomic PSO swap
   (audit-0ulp? : :boolean)) ;; #t => certified strict Audit0ULP
  transparent: #t
  final: #t
  id: tao3k/kontinuum#staged-kernel-spec)

(defstruct kernel-profile-desc
  ((id                  : :symbol)
   (backend             : :symbol)   ;; 'apple-metal | 'cuda | 'portable-cpu
   (silicon-target      : :symbol)   ;; 'apple8-m2pro | 'apple9-m3m4 | 'cuda-sm89 | 'cuda-sm90 | 'cpu-simd
   (state-kind          : :fixnum)   ;; -1=any | 0=paged-kv | 1=mla-latent | 2=ssm-snapshot
   (weight-dtype        : :symbol)   ;; 'any | 'ptq1_0 | 'q2t | 'q4_0 | 'fp8_e4m3 | 'mxfp4
   (dispatch-rules      : :list)     ;; list of `kernel-dispatch-rule`
   (staged-specs        : :list)     ;; list of `staged-kernel-spec`
   (require-audit-0ulp? : :boolean)
   (max-sram-bytes      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#kernel-profile-desc)

;;; Pure functional delta overlay (compiled AOT lowering helper for POO `@` / `.mix` extension).
(def (overlay-kernel-profile (base : kernel-profile-desc)
                             (new-id : :symbol)
                             backend: (bk : :symbol := 'inherit)
                             silicon-target: (tgt : :symbol := 'inherit)
                             state-kind: (sk : :fixnum := -2)
                             weight-dtype: (wd : :symbol := 'inherit)
                             extra-rules: (extra-rules : :list := '())
                             replace-rules: (rep-rules : :list := '())
                             extra-specs: (extra-specs : :list := '())
                             replace-specs: (rep-specs : :list := '())
                             require-audit-0ulp?: (req-0ulp? : :boolean := #f)
                             max-sram-bytes: (sram : :fixnum := 0))
  => kernel-profile-desc
  (using (b base :- kernel-profile-desc)
    (make-kernel-profile-desc
      new-id
      (if (eq? bk 'inherit) b.backend bk)
      (if (eq? tgt 'inherit) b.silicon-target tgt)
      (if (fx= sk -2) b.state-kind sk)
      (if (eq? wd 'inherit) b.weight-dtype wd)
      (if (pair? rep-rules) rep-rules (append extra-rules b.dispatch-rules))
      (if (pair? rep-specs) rep-specs (append b.staged-specs extra-specs))
      (or b.require-audit-0ulp? req-0ulp?)
      (if (fx> sram 0) sram b.max-sram-bytes))))

(def +kp-fnv64-prime+ 1099511628211)
(def +kp-u64-mask+    #xffffffffffffffff)

(def (%kp-fnv64-mix-u32 (h : :integer) (v : :fixnum)) => :integer
  (let* ((b0 (bitwise-and v #xff))
         (b1 (bitwise-and (fxarithmetic-shift-right v 8) #xff))
         (b2 (bitwise-and (fxarithmetic-shift-right v 16) #xff))
         (b3 (bitwise-and (fxarithmetic-shift-right v 24) #xff))
         (h0 (bitwise-and (* (bitwise-xor h  b0) +kp-fnv64-prime+) +kp-u64-mask+))
         (h1 (bitwise-and (* (bitwise-xor h0 b1) +kp-fnv64-prime+) +kp-u64-mask+))
         (h2 (bitwise-and (* (bitwise-xor h1 b2) +kp-fnv64-prime+) +kp-u64-mask+)))
    (bitwise-and (* (bitwise-xor h2 b3) +kp-fnv64-prime+) +kp-u64-mask+)))

(def (%kp-fnv64-mix-sym (h : :integer) (sym : :symbol)) => :integer
  (let* ((s (symbol->string sym))
         (n (string-length s)))
    (let lp ((i 0) (acc h))
      (if (fx>= i n)
        (%kp-fnv64-mix-u32 acc n)
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor acc (char->integer (string-ref s i)))
                            +kp-fnv64-prime+)
                         +kp-u64-mask+))))))

(def (kernel-profile-digest-fnv64 (kp : kernel-profile-desc)) => :integer
  (using (k kp :- kernel-profile-desc)
    (let* ((h0 (kernel-dispatch-table-digest-fnv64
                 k.dispatch-rules k.max-sram-bytes k.require-audit-0ulp?))
           (h1 (%kp-fnv64-mix-sym h0 k.id))
           (h2 (%kp-fnv64-mix-sym h1 k.silicon-target))
           (h3 (%kp-fnv64-mix-u32 h2 (fxmax 0 (fx+ k.state-kind 1)))))
      (let lp ((xs k.staged-specs) (h h3))
        (if (null? xs)
          (if (= h 0) 1 h)
          (using (s (car xs) :- staged-kernel-spec)
            (let* ((a0 (%kp-fnv64-mix-sym h  s.op-key))
                   (a1 (%kp-fnv64-mix-sym a0 s.dim-role))
                   (a2 (%kp-fnv64-mix-u32 a1 s.bm))
                   (a3 (%kp-fnv64-mix-u32 a2 (if s.promotable? 1 0))))
              (lp (cdr xs) a3))))))))

;;; Neutral portable CPU base profile (zero platform assumptions).
(def +kernel-profile-portable-cpu+
  (make-kernel-profile-desc
    'portable-cpu 'portable-cpu 'cpu-simd -1 'any
    +portable-cpu-rules+ '() #t 32768))
