;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        (only-in :tao3k/kontinuum/profiles/inference/profile-records make-kernel-dispatch-rule)
        :tao3k/kontinuum/profiles/inference/types)

(include "conformance-funflow-runner.ss")

(def (%mk-dtype-cap sym slot sram fast? fused? audit?)
  (.o dtype-sym: sym
      c-enum: sym
      ext-slot: slot
      msl-name: "k_gemv"
      block-elems: 32
      tiled-amx?: fused?
      fused-swiglu?: fused?
      fused-multi?: fused?
      fast-b1-gemv?: fast?
      fast-b1-swiglu?: fast?
      fast-b1-multi?: fast?
      audit-0ulp?: audit?
      max-sram-bytes: sram))

(.def (ProfilesInferenceTypesContractSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-inference-types-contract-safety"
  source-path:          "profiles/inference/types.ss"
  boundary-probe-id:    "profiles-inference-types-contract-safety:bounds"
  concurrency-probe-id: "profiles-inference-types-contract-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. O(1) immutable eq? enum validators across all 6 domains
    (cf-assert-true!  "enum-sk"   (inference-enum-valid? 'state-kind 'paged-kv))
    (cf-assert-true!  "enum-be"   (inference-enum-valid? 'backend 'apple-metal))
    (cf-assert-true!  "enum-wm"   (inference-enum-valid? 'weight-mem-mode 'mmap-q2t))
    (cf-assert-true!  "enum-kv"   (inference-enum-valid? 'kv-dtype 'q8_0))
    (cf-assert-true!  "enum-pp"   (inference-enum-valid? 'prefix-publish 'exact-boundary))
    (cf-assert-true!  "enum-t3"   (inference-enum-valid? 'tier3-mode 'kslab-plus-kssm))
    (cf-assert-false! "enum-badv" (inference-enum-valid? 'backend 'bogus))
    (cf-assert-false! "enum-badd" (inference-enum-valid? 'unknown-domain 'apple-metal))
    (cf-assert-false! "enum-non"  (inference-enum-valid? "backend" 'apple-metal))

    ;; 2. Memory watermark strict ordering
    (cf-assert-true!  "wm-ok"     (memory-watermarks-ordered? 4096 50 75 100 10 0))
    (cf-assert-false! "wm-negmb"  (memory-watermarks-ordered? -1 50 75 100 10 0))
    (cf-assert-false! "wm-lo49"   (memory-watermarks-ordered? 4096 49 75 100 10 0))
    (cf-assert-false! "wm-eq-sh"  (memory-watermarks-ordered? 4096 75 75 100 10 0))
    (cf-assert-false! "wm-eq-hc"  (memory-watermarks-ordered? 4096 60 90 90 10 0))
    (cf-assert-false! "wm-hi101"  (memory-watermarks-ordered? 4096 60 80 101 10 0))
    (cf-assert-false! "wm-probe9" (memory-watermarks-ordered? 4096 60 80 95 9 0))
    (cf-assert-false! "wm-cold-1" (memory-watermarks-ordered? 4096 60 80 95 10 -1))

    ;; 3. Speculation, hardware & concurrency bounds coherence
    (cf-assert-true!  "spec-ok"   (speculation-bounds-coherent? 4 2 6 8 4 1 4 8 64 50 128))
    (cf-assert-false! "spec-mw0"  (speculation-bounds-coherent? 0 2 6 8 4 1 4 8 64 50 128))
    (cf-assert-false! "spec-ng"   (speculation-bounds-coherent? 4 7 6 8 4 1 4 8 64 50 128))
    (cf-assert-false! "spec-hp"   (speculation-bounds-coherent? 4 2 6 -1 4 1 4 8 64 50 128))
    (cf-assert-false! "spec-srm"  (speculation-bounds-coherent? 4 2 6 8 4 1 4 8 -1 50 128))
    (cf-assert-false! "spec-mvr"  (speculation-bounds-coherent? 4 2 6 8 4 1 4 8 64 50 8))

    (cf-assert-true!  "hw-ok"     (hardware-bounds-coherent? 32768 32768 1024 512 4096 8))
    (cf-assert-false! "hw-sram0"  (hardware-bounds-coherent? 0 32768 1024 512 4096 8))
    (cf-assert-false! "hw-negp"   (hardware-bounds-coherent? 32768 32768 -1 512 4096 8))
    (cf-assert-false! "hw-negr"   (hardware-bounds-coherent? 32768 32768 1024 -1 4096 8))
    (cf-assert-false! "hw-negt"   (hardware-bounds-coherent? 32768 32768 1024 512 -1 8))
    (cf-assert-false! "hw-w0"     (hardware-bounds-coherent? 32768 32768 1024 512 4096 0))

    (cf-assert-true!  "conc-ok"   (concurrency-bounds-coherent? 8 64 1 1 1 1 1 1 2 2 4))
    (cf-assert-false! "conc-pw0"  (concurrency-bounds-coherent? 0 64 1 1 1 1 1 1 2 2 4))
    (cf-assert-false! "conc-pw33" (concurrency-bounds-coherent? 33 64 1 1 1 1 1 1 2 2 4))
    (cf-assert-false! "conc-mb0"  (concurrency-bounds-coherent? 8 64 0 1 1 1 1 1 2 2 4))
    (cf-assert-false! "conc-sl0"  (concurrency-bounds-coherent? 8 64 1 1 1 1 1 1 0 2 4))
    (cf-assert-false! "conc-ln5"  (concurrency-bounds-coherent? 8 64 1 1 1 1 1 1 2 5 4))

    ;; 4. O(N+M) kernel-matrix slot bijection + duplicate dtype rejection + POO contracts
    (let* ((r0 (%mk-dtype-cap 'q8_0 0 16384 #t #t #t))
           (r1 (%mk-dtype-cap 'f16  1 16384 #t #t #t))
           (r1-gap (%mk-dtype-cap 'f16 2 16384 #t #t #t))
           (r1-dup-slot (%mk-dtype-cap 'f16 0 16384 #t #t #t))
           (r1-dup-dt (%mk-dtype-cap 'q8_0 1 16384 #t #t #t))
           (r1-no-fast (%mk-dtype-cap 'f16 1 16384 #f #t #t))
           (r1-no-fused (%mk-dtype-cap 'f16 1 16384 #t #f #t))
           (r1-no-audit (%mk-dtype-cap 'f16 1 16384 #t #t #f))
           (r1-big-sram (%mk-dtype-cap 'f16 1 65536 #t #t #t)))
      (cf-assert-true!  "dcap-ok"     (element? DtypeCapabilityContract r0))
      (cf-assert-false! "dcap-noaud"  (element? DtypeCapabilityContract r1-no-audit))
      (cf-assert-true!  "km-ok"       (kernel-matrix-rows-coherent? (list r0 r1) '(q8_0 f16) 32768 #t #t))
      (cf-assert-true!  "km-relaxed"  (kernel-matrix-rows-coherent? (list r0 r1-no-fast) '(q8_0) 32768 #f #f))
      (cf-assert-false! "km-empty"    (kernel-matrix-rows-coherent? '() '(q8_0) 32768 #t #t))
      (cf-assert-false! "km-gap"      (kernel-matrix-rows-coherent? (list r0 r1-gap) '(q8_0 f16) 32768 #t #t))
      (cf-assert-false! "km-dupslot"  (kernel-matrix-rows-coherent? (list r0 r1-dup-slot) '(q8_0 f16) 32768 #t #t))
      (cf-assert-false! "km-dupdt"    (kernel-matrix-rows-coherent? (list r0 r1-dup-dt) '(q8_0) 32768 #t #t))
      (cf-assert-false! "km-missreq"  (kernel-matrix-rows-coherent? (list r0 r1) '(q8_0 f16 f32) 32768 #t #t))
      (cf-assert-false! "km-nofast"   (kernel-matrix-rows-coherent? (list r0 r1-no-fast) '(q8_0 f16) 32768 #t #t))
      (cf-assert-false! "km-nofused"  (kernel-matrix-rows-coherent? (list r0 r1-no-fused) '(q8_0 f16) 32768 #t #t))
      (cf-assert-false! "km-sramovf"  (kernel-matrix-rows-coherent? (list r0 r1-big-sram) '(q8_0 f16) 32768 #t #t))
      (let ((km (.o profile-id: 'm2-matrix
                    backend: 'apple-metal
                    silicon-target: 'apple-m2-pro
                    max-sram-bytes: 32768
                    require-full-fast-b1?: #t
                    require-full-fusion?: #t
                    required-dtypes: '(q8_0 f16)
                    dtype-rows: (list r0 r1)))
            (me (.o profile-id: 'mem-env
                    max-unified-mb: 16384
                    soft-pct: 65 hard-pct: 80 crit-pct: 92
                    probe-interval-ms: 100
                    preempt-on-hard?: #t
                    rolling-cold-layers: 2))
            (hw (.o profile-id: 'hw-m2
                    backend: 'apple-metal
                    silicon-target: 'apple-m2-pro
                    max-sram-bytes: 32768
                    ram-mib: 32768
                    ssm-pool-mib: 512
                    ssm-ring-max-mib: 256
                    tier3-disk-mib: 2048
                    host-workers: 8))
            (sp (.o profile-id: 'spec-1
                    max-w: 4 max-ngram: 6 min-ngram: 2
                    hash-probes: 8 own-scans: 4
                    ssm-stride-low: 1 ssm-stride-high: 4 ssm-stride-thresh: 8
                    ssm-ring-max-mib: 64 cohort-gate-pct: 50
                    allow-hetero-hijack?: #f max-verify-rows: 128
                    fair-share-concurrent?: #t))
            (cp (.o profile-id: 'conc-1
                    pool-workers: 8 pool-scratch-cap: 64
                    min-batch-tokenize: 1 min-batch-c4-compile: 1
                    min-batch-cold-dfa: 1 min-batch-warm-dfa: 1
                    min-batch-sample: 1 min-batch-spec-verify: 1
                    kv-slice-slabs: 2 io-prefetch-lanes: 2
                    cont-vm-quanta-per-tick: 4))
            (sv (.o profile-id: 'serv-1
                    weight-mem-mode: 'mmap-q2t kv-dtype: 'q8_0 ssm-state-dtype: 'f16
                    spec-window: 4 prefill-chunk-tokens: 64 tier3-enabled?: #t
                    ssm-ring-max-mib: 64 reserved-active-ssm-slots: 4
                    require-poo-contract?: #t require-audit-0ulp?: #t require-formal-proof?: #t))
            (gf (.o require-poo-contract?: #t require-audit-0ulp?: #t require-formal-proof?: #t))
            (md (.o profile-id: 'mod-1 family: 'qwen3 state-kind: 'paged-kv
                    decoupled-ssm?: #f ssm-slot-bytes: 0 kv-block-bytes: 4096
                    n-layers: 32 weight-dtype: 'q8_0
                    prefix-publish-policy: 'exact-boundary tier3-cartridge-mode: 'kslab-only
                    default-spec-window: 4 default-prefill-chunk: 64)))
        (cf-assert-true! "km-contract"   (element? TargetKernelMatrixContract km))
        (cf-assert-true! "me-contract"   (element? MemoryEnvelopeContract me))
        (cf-assert-true! "hw-contract"   (element? HardwareProfileContract hw))
        (cf-assert-true! "sp-contract"   (element? SpeculationProfileContract sp))
        (cf-assert-true! "cp-contract"   (element? ConcurrencyProfileContract cp))
        (cf-assert-true! "sv-contract"   (element? ServingProfileContract sv))
        (cf-assert-true! "gf-contract"   (element? GovernanceFloorContract gf))
        (cf-assert-true! "md-contract"   (element? ModelRuntimeConfigContract md))
        (let ((kd (.o profile-id: 'kd-1
                      silicon-target: 'apple-m2-pro
                      dispatch-rules:
                      (list (make-kernel-dispatch-rule
                              'linear 'any 'any 1 65536 1 1048576 1024 #t 301 "cpu_simd_4bx4n_0ulp")))))
          (cf-assert-true! "pb-bounds-ok"
            (element? ProfileBundleContract
              (.o model-profile: md hardware-profile: hw kernel-profile: kd
                  serving-profile: sv concurrency-profile: cp memory-envelope: me
                  governance-floor: gf actual-ssm-pool-slots: 4 generation: 1)))
          (cf-assert-false! "pb-bounds-bad"
            (element? ProfileBundleContract
              (.o model-profile: md hardware-profile: hw kernel-profile: kd
                  serving-profile: sv concurrency-profile: cp memory-envelope: me
                  governance-floor: gf actual-ssm-pool-slots: -2 generation: 1)))))))

  state-check!:
  (lambda (st _idx)
    (let ((sp  (cf-jint  (cf-jref st "softPct")))
          (hp  (cf-jint  (cf-jref st "hardPct")))
          (cp  (cf-jint  (cf-jref st "critPct")))
          (nr  (cf-jint  (cf-jref st "matrixRows")))
          (bij (cf-jbool (cf-jref st "slotsBijective")))
          (unq (cf-jbool (cf-jref st "uniqueDtypes")))
          (uo  (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-bij"       bij)
      (cf-assert-true!  "st-uniq"      unq)
      (cf-assert-true!  "st-wm-ord"    (memory-watermarks-ordered? 8192 sp hp cp 100 2))
      (let* ((syms '(q8_0 f16 f32 q4_k))
             (rows (let lp ((i 0) (acc '()))
                     (if (fx>= i nr)
                       (reverse acc)
                       (lp (fx+ i 1)
                           (cons (%mk-dtype-cap (list-ref syms i) i 16384 #t #t #t) acc))))))
        (cf-assert-true! "st-km-ok" (kernel-matrix-rows-coherent? rows '(q8_0) 32768 #t #t)))))

  concurrency-step!:
  (lambda (wid it)
    (let ((r0 (%mk-dtype-cap 'q8_0 0 16384 #t #t #t))
          (r1 (%mk-dtype-cap 'f16  1 16384 #t #t #t)))
      (cf-assert-true! "w-enum" (inference-enum-valid? 'backend 'apple-metal))
      (cf-assert-true! "w-wm"   (memory-watermarks-ordered? 4096 60 80 95 50 (fxmodulo (fx+ wid it) 4)))
      (cf-assert-true! "w-km"   (kernel-matrix-rows-coherent? (list r0 r1) '(q8_0 f16) 32768 #t #t))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sp (cf-jint (cf-jref final-st "softPct")))
          (hp (cf-jint (cf-jref final-st "hardPct")))
          (cp (cf-jint (cf-jref final-st "critPct")))
          (r0 (%mk-dtype-cap 'q8_0 0 16384 #t #t #t))
          (r1-dup (%mk-dtype-cap 'q8_0 1 16384 #t #t #t)))
      (cf-assert-false! "attack-wm-rejected" (memory-watermarks-ordered? 4096 sp hp cp 100 0))
      (cf-assert-false! "attack-dup-dtype-rejected"
        (kernel-matrix-rows-coherent? (list r0 r1-dup) '(q8_0) 32768 #t #t)))))

(def (main . args)
  (conformance-funflow-main! ProfilesInferenceTypesContractSafetySpec. args))
