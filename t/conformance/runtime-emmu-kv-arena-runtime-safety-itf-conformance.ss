;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/emmu-arena-runtime.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime)

(include "conformance-funflow-runner.ss")

(.def (RuntimeEmmuKvArenaRuntimeSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-kv-arena-runtime-safety"
  source-path:          "runtime/emmu-kv/emmu-arena-runtime.ss"
  boundary-probe-id:    "runtime-emmu-kv-arena-runtime-safety:bounds"
  concurrency-probe-id: "runtime-emmu-kv-arena-runtime-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Arena dimension bounds & sealed runtime ops
    (cf-assert-true!  "ops-sealed"      (emmu-arena-runtime-ops-sealed?))
    (cf-assert-eq!    "max-blk-bytes"   +emmu-arena-max-block-bytes+ 67108864)
    (cf-assert-true!  "dims-min"        (emmu-arena-dimensions-valid? 1 1))
    (cf-assert-true!  "dims-max-blk"    (emmu-arena-dimensions-valid? 4 +emmu-arena-max-block-bytes+))
    (cf-assert-false! "dims-zero-blks"  (emmu-arena-dimensions-valid? 0 64))
    (cf-assert-false! "dims-neg-blks"   (emmu-arena-dimensions-valid? -1 64))
    (cf-assert-false! "dims-zero-bytes" (emmu-arena-dimensions-valid? 4 0))
    (cf-assert-false! "dims-neg-bytes"  (emmu-arena-dimensions-valid? 4 -8))
    (cf-assert-false! "dims-over-bytes" (emmu-arena-dimensions-valid? 4 (fx+ +emmu-arena-max-block-bytes+ 1)))
    (cf-assert-false! "dims-bad-mb"     (emmu-arena-dimensions-valid? "4" 64))
    (cf-assert-false! "dims-bad-bb"     (emmu-arena-dimensions-valid? 4 "64"))

    ;; 2. Byte-DFA query & step validators
    (cf-assert-true!  "dfa-q-min"       (emmu-dfa-query-valid? 1 0))
    (cf-assert-true!  "dfa-q-ok"        (emmu-dfa-query-valid? 128 5))
    (cf-assert-false! "dfa-q-zero-v"    (emmu-dfa-query-valid? 0 0))
    (cf-assert-false! "dfa-q-neg-v"     (emmu-dfa-query-valid? -4 0))
    (cf-assert-false! "dfa-q-neg-st"    (emmu-dfa-query-valid? 128 -1))
    (cf-assert-false! "dfa-q-bad-v"     (emmu-dfa-query-valid? "v" 0))
    (cf-assert-false! "dfa-q-bad-st"    (emmu-dfa-query-valid? 128 "s"))

    (cf-assert-true!  "dfa-s-min"       (emmu-dfa-step-valid? 0 0))
    (cf-assert-true!  "dfa-s-ok"        (emmu-dfa-step-valid? 3 42))
    (cf-assert-false! "dfa-s-neg-st"    (emmu-dfa-step-valid? -1 0))
    (cf-assert-false! "dfa-s-neg-tok"   (emmu-dfa-step-valid? 0 -1))
    (cf-assert-false! "dfa-s-bad-st"    (emmu-dfa-step-valid? "s" 0))
    (cf-assert-false! "dfa-s-bad-tok"   (emmu-dfa-step-valid? 0 "t"))

    ;; 3. Fail-closed rejections in emmu-arena-create and DFA entrypoints
    (cf-assert-true! "create-rej-zero-blks"  (cf-rejects-error? (lambda () (emmu-arena-create 0 64))))
    (cf-assert-true! "create-rej-zero-bytes" (cf-rejects-error? (lambda () (emmu-arena-create 4 0))))
    (cf-assert-true! "create-rej-over-bytes" (cf-rejects-error? (lambda () (emmu-arena-create 4 (fx+ +emmu-arena-max-block-bytes+ 1)))))
    (cf-assert-true! "dfa-mask-rej-v0"       (cf-rejects-error? (lambda () (emmu-dfa-get-state-mask #f #f 0 0))))
    (cf-assert-true! "dfa-mask-rej-neg-st"   (cf-rejects-error? (lambda () (emmu-dfa-get-state-mask #f #f 64 -1))))
    (cf-assert-true! "dfa-step-rej-neg-st"   (cf-rejects-error? (lambda () (emmu-dfa-step-token #f #f -1 0))))
    (cf-assert-true! "dfa-step-rej-neg-tok"  (cf-rejects-error? (lambda () (emmu-dfa-step-token #f #f 0 -1))))
    (cf-assert-true! "dfa-allow-rej-v0"      (cf-rejects-error? (lambda () (emmu-dfa-state-allowed-tokens-s32! #f #f 0 0 8 #f))))
    (cf-assert-true! "dfa-allow-rej-neg-k"   (cf-rejects-error? (lambda () (emmu-dfa-state-allowed-tokens-s32! #f #f 64 0 -1 #f))))
    (cf-assert-true! "dfa-jump-rej-neg-st"   (cf-rejects-error? (lambda () (emmu-dfa-jump-forward-s32! #f #f 64 -1 4 #f #f))))
    (cf-assert-true! "dfa-jump-rej-neg-len"  (cf-rejects-error? (lambda () (emmu-dfa-jump-forward-s32! #f #f 64 0 -1 #f #f))))

    ;; 4. Live mmap-backed arena + COW seq + vocab bitset round-trip
    (let* ((arena (emmu-arena-create 8 64))
           (seq   (emmu-seq-create arena 4))
           (b0    (emmu-seq-append-new-block! seq))
           (src   (make-u8vector 64 77))
           (dst   (make-u8vector 64 0)))
      (cf-assert-true! "arena-pred"   (emmu-slab-arena? arena))
      (cf-assert-true! "seq-pred"     (emmu-seq? seq))
      (cf-assert-eq!   "seq-cnt-1"    (emmu-seq-block-count seq) 1)
      (emmu-slab-write-bytes! arena b0 src 0 64)
      (emmu-slab-read-bytes!  arena b0 dst 0 64)
      (cf-assert-eq!   "slab-rw-b0"   (u8vector-ref dst 0) 77)
      (cf-assert-eq!   "slab-rw-b63"  (u8vector-ref dst 63) 77)
      (let ((forked (emmu-seq-fork seq)))
        (cf-assert-eq! "fork-cnt-1"   (emmu-seq-block-count forked) 1)
        (emmu-seq-release-all! forked))
      (emmu-seq-release-all! seq)
      (cf-assert-eq!   "arena-live-0" (emmu-arena-live-blocks arena) 0)
      (emmu-arena-destroy! arena))

    (let ((bs (emmu-bitset-create 64)))
      (emmu-bitset-clear-all! bs)
      (cf-assert-eq!    "bs-pop-0"    (emmu-bitset-popcount bs) 0)
      (emmu-bitset-allow! bs 7)
      (emmu-bitset-allow! bs 42)
      (cf-assert-eq!    "bs-pop-2"    (emmu-bitset-popcount bs) 2)
      (cf-assert-eq!    "bs-allows-7" (emmu-bitset-allows? bs 7) 1)
      (emmu-bitset-ban! bs 7)
      (cf-assert-eq!    "bs-ban-7"    (emmu-bitset-allows? bs 7) 0)
      (emmu-bitset-destroy! bs)))

  state-check!:
  (lambda (st _idx)
    (let* ((mb     (cf-jint  (cf-jref st "maxBlocks")))
           (bb     (cf-jint  (cf-jref st "blockBytes")))
           (vs     (cf-jint  (cf-jref st "vocabSize")))
           (dst    (cf-jint  (cf-jref st "dfaState")))
           (sealed (cf-jbool (cf-jref st "opsSealed")))
           (uo     (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and sealed (emmu-arena-runtime-ops-sealed?)))
      (cf-assert-true!  "st-dims-ok"   (emmu-arena-dimensions-valid? mb bb))
      (cf-assert-true!  "st-dfa-ok"    (emmu-dfa-query-valid? vs dst))
      (let* ((arena (emmu-arena-create mb bb))
             (b     (emmu-slab-alloc! arena)))
        (cf-assert-eq! "st-live-1" (emmu-arena-live-blocks arena) 1)
        (emmu-slab-release! arena b)
        (cf-assert-eq! "st-live-0" (emmu-arena-live-blocks arena) 0)
        (emmu-arena-destroy! arena))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((arena (emmu-arena-create 4 64))
           (b     (emmu-slab-alloc! arena))
           (bs    (emmu-bitset-create 64))
           (tok   (fxmodulo (fx+ (fx* wid 13) it) 64)))
      (emmu-bitset-clear-all! bs)
      (emmu-bitset-allow! bs tok)
      (cf-assert-eq!   "w-bs-allow"  (emmu-bitset-allows? bs tok) 1)
      (cf-assert-true! "w-dims-ok"   (emmu-arena-dimensions-valid? 4 64))
      (cf-assert-true! "w-dfa-ok"    (emmu-dfa-step-valid? 0 tok))
      (emmu-bitset-destroy! bs)
      (emmu-slab-release! arena b)
      (cf-assert-eq!   "w-live-0"    (emmu-arena-live-blocks arena) 0)
      (emmu-arena-destroy! arena)))

  attack-check!:
  (lambda (final-st _doc)
    (let ((mb (cf-jint (cf-jref final-st "maxBlocks")))
          (bb (cf-jint (cf-jref final-st "blockBytes")))
          (vs (cf-jint (cf-jref final-st "vocabSize")))
          (st (cf-jint (cf-jref final-st "dfaState"))))
      (cf-assert-false! "atk-dims-rej"   (emmu-arena-dimensions-valid? mb bb))
      (cf-assert-false! "atk-dfa-q-rej"  (emmu-dfa-query-valid? vs st))
      (cf-assert-false! "atk-dfa-s-rej"  (emmu-dfa-step-valid? st -1))
      (cf-assert-true!  "atk-create-err" (cf-rejects-error? (lambda () (emmu-arena-create mb bb)))))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuKvArenaRuntimeSafetySpec. args))
