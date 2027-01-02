;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/cluster-gateway/zerocopy-head-and-breath.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (ServerIdwrMeshZerocopyHeadSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-idwr-mesh-zerocopy-head-safety"
  source-path:          "server/http-plane/features/cluster-gateway/zerocopy-head-and-breath.ss"
  boundary-probe-id:    "server-idwr-mesh-zerocopy-head-safety:bounds"
  concurrency-probe-id: "server-idwr-mesh-zerocopy-head-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Acquire/release handle liveness & closed-handle rejection
    (let ((open-h   (.o (:: @ ZeroCopyEmbdHead.) handle-box: (make-atomic-box #t) gguf-path: "test.gguf"))
          (closed-h (.o (:: @ ZeroCopyEmbdHead.) handle-box: (make-atomic-box #f) gguf-path: "test.gguf")))
      (cf-assert-true!  "head-open"       (zerocopy-head-open? open-h))
      (cf-assert-false! "head-closed"     (zerocopy-head-open? closed-h))
      (cf-assert-false! "head-nil"        (zerocopy-head-open? #f))
      (cf-assert-false! "head-proto"      (zerocopy-head-open? ZeroCopyEmbdHead.))
      (close-zerocopy-embd-head! open-h)
      (cf-assert-false! "head-post-close" (zerocopy-head-open? open-h))
      ;; Closed handle fails closed before touching C FFI
      (cf-assert-rejects! "embd-closed"
        (lambda () (zerocopy-embd-lookup-wave! open-h (u32vector 1))))
      (cf-assert-rejects! "wave-closed"
        (lambda () (zerocopy-lm-head-neon-wave! open-h (f32vector 1.0) 1 32 2)))
      (cf-assert-rejects! "short-closed"
        (lambda () (zerocopy-lm-head-shortlist-neon! open-h (f32vector 1.0) 1 0 16 2))))

    ;; 2. NEON wavefront & shortlist parameter validators + fail-closed entry rejection
    (cf-assert-true!  "wave-p-ok"    (zerocopy-neon-wave-params-valid? 16 64 4 128))
    (cf-assert-true!  "wave-p-max"   (zerocopy-neon-wave-params-valid? 4096 4096 256 1))
    (cf-assert-false! "wave-wt-0"    (zerocopy-neon-wave-params-valid? 0 64 4 128))
    (cf-assert-false! "wave-wt-hi"   (zerocopy-neon-wave-params-valid? 4097 64 4 128))
    (cf-assert-false! "wave-tm-0"    (zerocopy-neon-wave-params-valid? 16 0 4 128))
    (cf-assert-false! "wave-tm-hi"   (zerocopy-neon-wave-params-valid? 16 4097 4 128))
    (cf-assert-false! "wave-nt-0"    (zerocopy-neon-wave-params-valid? 16 64 0 128))
    (cf-assert-false! "wave-nt-hi"   (zerocopy-neon-wave-params-valid? 16 64 257 128))
    (cf-assert-false! "wave-hl-0"    (zerocopy-neon-wave-params-valid? 16 64 4 0))

    (cf-assert-true!  "shrt-p-ok"    (zerocopy-shortlist-params-valid? 8 0 1024 4 128))
    (cf-assert-true!  "shrt-p-max"   (zerocopy-shortlist-params-valid? 4096 10 1048576 256 1))
    (cf-assert-false! "shrt-wt-0"    (zerocopy-shortlist-params-valid? 0 0 1024 4 128))
    (cf-assert-false! "shrt-st-neg"  (zerocopy-shortlist-params-valid? 8 -1 1024 4 128))
    (cf-assert-false! "shrt-cnt-0"   (zerocopy-shortlist-params-valid? 8 0 0 4 128))
    (cf-assert-false! "shrt-cnt-hi"  (zerocopy-shortlist-params-valid? 8 0 1048577 4 128))
    (cf-assert-false! "shrt-nt-0"    (zerocopy-shortlist-params-valid? 8 0 1024 0 128))
    (cf-assert-false! "shrt-hl-0"    (zerocopy-shortlist-params-valid? 8 0 1024 4 0))

    ;; Open handle still rejects bad wave/shortlist/embd params before touching FFI
    (let ((open-h (.o (:: @ ZeroCopyEmbdHead.) handle-box: (make-atomic-box #t) gguf-path: "test.gguf")))
      (cf-assert-rejects! "embd-empty-tids"
        (lambda () (zerocopy-embd-lookup-wave! open-h (u32vector))))
      (cf-assert-rejects! "wave-bad-wt"
        (lambda () (zerocopy-lm-head-neon-wave! open-h (f32vector 1.0) 0 32 2)))
      (cf-assert-rejects! "short-bad-cnt"
        (lambda () (zerocopy-lm-head-shortlist-neon! open-h (f32vector 1.0) 1 0 0 2))))

    ;; 3. Spine-breathe u32vector stride bounds validator & entry rejection
    (let ((eids-ok  (make-u32vector 16 0))
          (eids-sh  (make-u32vector 15 0))
          (fake-sw  (.o handle-box: (make-atomic-box #f)
                        spine-eids-vec: (vector (u32vector 1 2) (u32vector 3 4)))))
      (cf-assert-true!  "br-no-exp"   (spine-breathe-params-valid? 8 4 #f 0))
      (cf-assert-true!  "br-exp-ok"   (spine-breathe-params-valid? 8 4 eids-ok 4))
      (cf-assert-false! "br-ts-neg"   (spine-breathe-params-valid? -1 4 #f 0))
      (cf-assert-false! "br-ts-hi"    (spine-breathe-params-valid? 4097 4 #f 0))
      (cf-assert-false! "br-nl-neg"   (spine-breathe-params-valid? 8 -1 #f 0))
      (cf-assert-false! "br-nl-hi"    (spine-breathe-params-valid? 8 513 #f 0))
      (cf-assert-false! "br-st-neg"   (spine-breathe-params-valid? 8 4 #f -1))
      (cf-assert-false! "br-st-hi"    (spine-breathe-params-valid? 8 4 #f 4097))
      (cf-assert-false! "br-exp-shrt" (spine-breathe-params-valid? 8 4 eids-sh 4))
      (cf-assert-false! "br-exp-type" (spine-breathe-params-valid? 8 4 'not-u32 4))
      (cf-assert-rejects! "br-entry-oob"
        (lambda () (spine-breathe-slots! fake-sw 8 (make-u32vector 3 0) 4)))
      ;; Exercise pure-Scheme spine-eids-vec-breathe! expansion & shrink copying
      (let ((sv   (vector (u32vector 1 2) (u32vector 3 4)))
            (eids (u32vector 10 11 12 13 20 21 22 23)))
        (spine-eids-vec-breathe! sv 4 eids 4)
        (cf-assert-eq! "br-exp-l0-0" (u32vector-ref (vector-ref sv 0) 0) 1)
        (cf-assert-eq! "br-exp-l0-1" (u32vector-ref (vector-ref sv 0) 1) 2)
        (cf-assert-eq! "br-exp-l0-2" (u32vector-ref (vector-ref sv 0) 2) 12)
        (cf-assert-eq! "br-exp-l0-3" (u32vector-ref (vector-ref sv 0) 3) 13)
        (cf-assert-eq! "br-exp-l1-2" (u32vector-ref (vector-ref sv 1) 2) 22)
        (cf-assert-eq! "br-exp-l1-3" (u32vector-ref (vector-ref sv 1) 3) 23)
        (spine-eids-vec-breathe! sv 1 #f 0)
        (cf-assert-eq! "br-shk-len"  (u32vector-length (vector-ref sv 0)) 1)
        (cf-assert-eq! "br-shk-val"  (u32vector-ref (vector-ref sv 0) 0) 1)))

    ;; 4. Unboxed compression ratio + 4-metric memory audit
    (cf-assert-true! "comp-exact"  (fl= (zerocopy-compression-ratio 256 32) 8.0))
    (cf-assert-true! "comp-zero-d" (fl= (zerocopy-compression-ratio 256 0) 0.0))
    (cf-assert-true! "comp-zero-n" (fl= (zerocopy-compression-ratio 0 32) 0.0))
    (cf-assert-true! "comp-neg"    (fl= (zerocopy-compression-ratio -1 32) 0.0))
    (let ((aud (memory-audit-4metric #f)))
      (cf-assert-true! "aud-phys" (fx>= (cdr (assq 'phys-footprint-mb aud)) 1))
      (cf-assert-eq!   "aud-mtl0" (cdr (assq 'mtl-alloc-mb aud)) 0)))

  state-check!:
  (lambda (st _idx)
    (let* ((wt (cf-jint  (cf-jref st "waveTokens")))
           (tm (cf-jint  (cf-jref st "tileMb")))
           (ts (cf-jint  (cf-jref st "targetSlots")))
           (ho (cf-jbool (cf-jref st "headOpen")))
           (uo (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-ho"        ho)
      (cf-assert-true!  "st-wave"      (zerocopy-neon-wave-params-valid? wt tm 4 128))
      (cf-assert-true!  "st-breathe"   (spine-breathe-params-valid? ts 4 #f 0))
      (cf-assert-true!  "st-ratio"     (fl> (zerocopy-compression-ratio (fx* tm 2) tm) 1.5))))

  concurrency-step!:
  (lambda (wid it)
    (let ((wt (fx+ 1 (fxmodulo (fx+ wid it) 64)))
          (tm (fx+ 16 (fx* (fxmodulo it 4) 16))))
      (cf-assert-true! "w-wave"  (zerocopy-neon-wave-params-valid? wt tm 4 64))
      (cf-assert-true! "w-shrt"  (zerocopy-shortlist-params-valid? wt 0 512 4 64))
      (cf-assert-true! "w-ratio" (fl= (zerocopy-compression-ratio (fx* tm 4) tm) 4.0))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((wt (cf-jint (cf-jref final-st "waveTokens")))
          (tm (cf-jint (cf-jref final-st "tileMb")))
          (ts (cf-jint (cf-jref final-st "targetSlots"))))
      (cf-assert-false! "attack-wave-zero-rejected"
        (zerocopy-neon-wave-params-valid? wt tm 4 128))
      (cf-assert-false! "attack-slots-neg-rejected"
        (spine-breathe-params-valid? ts 4 #f 0))
      (cf-assert-false! "attack-closed-head-rejected"
        (zerocopy-head-open? ZeroCopyEmbdHead.)))))

(def (main . args)
  (conformance-funflow-main! ServerIdwrMeshZerocopyHeadSafetySpec. args))
