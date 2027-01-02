;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/lazy-model-extents.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock
        :tao3k/kontinuum/runtime/emmu-kv/lazy-model-extents)

(include "conformance-funflow-runner.ss")

(def (%put-u32-le! out v)
  (write-u8 (fxand v 255) out)
  (write-u8 (fxand (fxarithmetic-shift-right v 8) 255) out)
  (write-u8 (fxand (fxarithmetic-shift-right v 16) 255) out)
  (write-u8 (fxand (fxarithmetic-shift-right v 24) 255) out))

(def (%put-u64-le! out v)
  (%put-u32-le! out (fxand v #xFFFFFFFF))
  (%put-u32-le! out 0))

(def (%put-gguf-str! out s)
  (let ((b (string->utf8 s)))
    (%put-u64-le! out (u8vector-length b))
    (write-subu8vector b 0 (u8vector-length b) out)))

(def (%write-synth-gguf! path)
  (let ((buf (call-with-output-u8vector '()
               (lambda (out)
                 ;; GGUF magic "GGUF", v3, ntens=2, nkv=1
                 (write-u8 71 out) (write-u8 71 out) (write-u8 85 out) (write-u8 70 out)
                 (%put-u32-le! out 3)
                 (%put-u64-le! out 2)
                 (%put-u64-le! out 1)
                 ;; KV0: general.alignment = 32 (vtype=4 u32)
                 (%put-gguf-str! out "general.alignment")
                 (%put-u32-le! out 4)
                 (%put-u32-le! out 32)
                 ;; Tensor 0: blk.0.ffn_gate_exps.weight (F32, 8 elems = 32B, rel=0)
                 (%put-gguf-str! out "blk.0.ffn_gate_exps.weight")
                 (%put-u32-le! out 1)
                 (%put-u64-le! out 8)
                 (%put-u32-le! out 0)
                 (%put-u64-le! out 0)
                 ;; Tensor 1: token_embd.weight (F16, 8 elems = 16B, rel=32)
                 (%put-gguf-str! out "token_embd.weight")
                 (%put-u32-le! out 1)
                 (%put-u64-le! out 8)
                 (%put-u32-le! out 1)
                 (%put-u64-le! out 32)))))
    (let* ((hdr-len (u8vector-length buf))
           (pad     (fxmodulo (fx- 32 (fxmodulo hdr-len 32)) 32))
           (payload (make-u8vector 48 0)))
      (let lp ((i 0 :- :fixnum))
        (when (fx< i 48)
          (u8vector-set! payload i (fxmodulo (fx+ i 17) 251))
          (lp (fx+ i 1))))
      (call-with-output-file (list path: path)
        (lambda (op)
          (write-subu8vector buf 0 hdr-len op)
          (when (fx> pad 0)
            (let ((z (make-u8vector pad 0)))
              (write-subu8vector z 0 pad op)))
          (write-subu8vector payload 0 48 op))))))

;; Hoisted shared ctx for true p8 multicore read/bounds stress without heap churn.
(def %p8-shared-lazy-ctx
  (lazy-model-attach-ctx #f 2 16 32 2 1 4096 0 0 0 1 1))

(.def (RuntimeEmmuLazyModelExtentsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-lazy-model-extents-safety"
  source-path:          "runtime/emmu-kv/lazy-model-extents.ss"
  boundary-probe-id:    "runtime-emmu-lazy-model-extents-safety:bounds"
  concurrency-probe-id: "runtime-emmu-lazy-model-extents-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed prototypes, slot bounds & floor budget fail-closed boundaries
    (cf-assert-true!  "sealed"    (lazy-model-extents-sealed?))
    (cf-assert-true!  "sb-ok"     (lazy-model-slot-bounds-valid? 0 0 2 2))
    (cf-assert-true!  "sb-max"    (lazy-model-slot-bounds-valid? 1 1 2 2))
    (cf-assert-false! "sb-neg-l"  (lazy-model-slot-bounds-valid? -1 0 2 2))
    (cf-assert-false! "sb-neg-e"  (lazy-model-slot-bounds-valid? 0 -1 2 2))
    (cf-assert-false! "sb-oob-l"  (lazy-model-slot-bounds-valid? 2 0 2 2))
    (cf-assert-false! "sb-oob-e"  (lazy-model-slot-bounds-valid? 0 2 2 2))
    (cf-assert-false! "sb-nl0"    (lazy-model-slot-bounds-valid? 0 0 0 2))
    (cf-assert-false! "sb-ne0"    (lazy-model-slot-bounds-valid? 0 0 2 0))
    (cf-assert-true!  "fb-auto"   (lazy-model-floor-budget-valid? 4096 4096 0))
    (cf-assert-true!  "fb-exact"  (lazy-model-floor-budget-valid? 4096 4096 8192))
    (cf-assert-false! "fb-short"  (lazy-model-floor-budget-valid? 4096 4096 8191))
    (cf-assert-false! "fb-neg"    (lazy-model-floor-budget-valid? 4096 4096 -1))
    (cf-assert-false! "fb-fl0"    (lazy-model-floor-budget-valid? 0 4096 8192))
    (cf-assert-false! "fb-pe0"    (lazy-model-floor-budget-valid? 4096 0 8192))

    ;; 2. Geometry floor report & fail-closed attach rejection
    (let ((r0 (lazy-model-physical-floor-report #f 4 16 32 2 4096 0 0 1))
          (r1 (lazy-model-physical-floor-report #f 4 16 32 2 4096 0 2 1)))
      (cf-assert-eq!   "r0-tl" (hash-get r0 "total_layers") 4)
      (cf-assert-eq!   "r0-rl" (hash-get r0 "resident_spine_layers") 4)
      (cf-assert-eq!   "r1-rl" (hash-get r1 "resident_spine_layers") 2)
      (cf-assert-true! "r1-lt" (< (hash-get r1 "emergent_floor_bytes")
                                  (hash-get r0 "emergent_floor_bytes")))
      (cf-assert-false! "att-short"
        (lazy-model-attach-ctx #f 4 16 32 2 1 4096 0
                               (- (hash-get r0 "emergent_floor_bytes") 1) 0 1 1)))
    (cf-assert-false! "att-nl0" (lazy-model-attach-ctx #f 0 16 32 2 1 4096 0 0 0 1 1))
    (cf-assert-false! "att-hd0" (lazy-model-attach-ctx #f 2 0 32 2 1 4096 0 0 0 1 1))
    (cf-assert-false! "att-vs0" (lazy-model-attach-ctx #f 2 16 0 2 1 4096 0 0 0 1 1))
    (cf-assert-false! "att-neg" (lazy-model-attach-ctx #f 2 16 32 2 1 4096 0 -10 0 1 1))

    ;; 3. Synthetic GGUF v3 index, extent reads, OOB fail-closed export/import, hot-pool sync & 0-ULP check
    (cf-assert-false! "no-gguf" (gguf-index-model-extents "/tmp/kont_w64_missing_xyz.gguf"))
    (let ((tmp-gguf "/tmp/kont_w64_synth_extents.gguf"))
      (unwind-protect
        (begin
          (%write-synth-gguf! tmp-gguf)
          (let ((idx (gguf-index-model-extents tmp-gguf)))
            (cf-assert-true! "idx-ok"  (hash-table? idx))
            (cf-assert-eq!   "idx-ver" (hash-get idx "version") 3)
            (cf-assert-eq!   "idx-sh"  (hash-get idx "shard_count") 1)
            (let* ((rep (lazy-model-physical-floor-report idx 1 16 32 2 4096 1024 0 1))
                   (ctx (lazy-model-attach-ctx idx 1 16 32 2 1 4096 1024
                                               (+ (hash-get rep "emergent_floor_bytes") 65536)
                                               0 1 1)))
              (cf-assert-true! "ctx-ok"   (lazy-overclock-ctx? ctx))
              (cf-assert-eq!   "seg-cnt"  (lazy-model-slot-segment-count ctx 0 0) 1)
              (cf-assert-eq!   "seg-len"  (lazy-model-slot-segment-len ctx 0 0 0) 16)
              (cf-assert-eq!   "slab-b"   (lazy-model-expert-slab-bytes ctx 0 0) 16)
              (cf-assert-true! "seg-off"  (> (lazy-model-slot-mmap-offset ctx 0 0) 0))
              (cf-assert-eq!   "seg-oob"  (lazy-model-slot-segment-len ctx 0 0 9) 0)
              ;; OOB export/import must fail closed (never vector OOB crash!)
              (let-values (((b0 l0 d0) (lazy-model-export-slab-u8 ctx -1 0)))
                (cf-assert-false! "exp-oob-l" b0)
                (cf-assert-eq!    "exp-oob-0" l0 0))
              (let-values (((b1 l1 d1) (lazy-model-export-slab-u8 ctx 0 9)))
                (cf-assert-false! "exp-oob-e" b1)
                (cf-assert-eq!    "exp-oob-d" d1 0))
              (cf-assert-eq! "imp-oob" (lazy-model-import-slab-u8! ctx 0 9 (make-u8vector 16 0) 16 0) 0)
              ;; Valid export + digest mismatch reject + valid import + record wave + sync + 0ulp verify
              (let-values (((buf len dg) (lazy-model-export-slab-u8 ctx 0 0)))
                (cf-assert-true! "exp-u8"  (u8vector? buf))
                (cf-assert-eq!   "exp-len" len 16)
                (cf-assert-eq!   "imp-bad-dg" (lazy-model-import-slab-u8! ctx 0 0 buf len (+ dg 1)) 0)
                (cf-assert-true! "imp-ok"  (fx>= (lazy-model-import-slab-u8! ctx 0 0 buf len dg) 1)))
              (lazy-model-record-wave! ctx "metal")
              (cf-assert-true! "hits-gt0" (> (lazy-model-slot-hits ctx 0 0) 0))
              (cf-assert-true! "res-gt0"  (> (lazy-model-resident-mmap-bytes ctx) 0))
              (lazy-model-sync-hot-pool! ctx)
              (cf-assert-true! "verify-0ulp" (lazy-model-verify-hot-pool-0ulp? ctx))
              (lazy-overclock-destroy! ctx))))
        (when (file-exists? tmp-gguf)
          (delete-file tmp-gguf))))
    ;; 4. Multi-layer top-k routing bound in `lazy-model-record-wave!` (kills fx< e k -> fx> e k)
    (let ((ctx2 (lazy-model-attach-ctx #f 2 16 32 3 1 4096 0 0 0 1 1)))
      (cf-assert-true! "ctx2-ok" (lazy-overclock-ctx? ctx2))
      (lazy-model-record-wave! ctx2 "metal")
      (cf-assert-eq!   "w2-l1e0" (lazy-model-slot-hits ctx2 1 0) 1)
      (cf-assert-eq!   "w2-l1e2" (lazy-model-slot-hits ctx2 1 2) 0)
      (lazy-overclock-destroy! ctx2)))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (lazy-model-extents-sealed?))
    (cf-assert-true! "p8-sb"     (lazy-model-slot-bounds-valid? (fxmodulo wid 2) (fxmodulo iter 2) 2 2))
    (cf-assert-false! "p8-sboob" (lazy-model-slot-bounds-valid? 2 0 2 2))
    (cf-assert-true! "p8-fb"     (lazy-model-floor-budget-valid? 4096 4096 8192))
    (cf-assert-true! "p8-hits"   (>= (lazy-model-slot-hits %p8-shared-lazy-ctx 0 0) 0))
    (cf-assert-false! "p8-hp"    (lazy-model-slot-in-hot-pool? %p8-shared-lazy-ctx 0 0))
    (cf-assert-true! "p8-res"    (>= (lazy-model-resident-mmap-bytes %p8-shared-lazy-ctx) 0)))

  check-state!:
  (lambda (st tag)
    (let ((pc    (cf-state-int  st "backingProtoCount"))
          (bad?  (cf-state-bool st "oobOrFloorBreachObserved"))
          (seal? (cf-state-bool st "lazyExtentsSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":protos") pc 2)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (lazy-model-extents-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuLazyModelExtentsSafetySpec. args))
