;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/substrate-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/substrate-capability)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%mk-mock-host id)
  (make-substrate-host-capability
    id
    (lambda () 1) (lambda () 8) (lambda () 4) (lambda () 12)
    (lambda () 32768) (lambda () 128) (lambda () 16384) (lambda () 2048)))

(def (%mk-mock-arena id)
  (make-substrate-arena-capability
    id
    (lambda (x) (and (vector? x) (eq? (vector-ref x 0) 'a)))
    (lambda (x) (and (vector? x) (eq? (vector-ref x 0) 's)))
    (lambda (mb bpb) (vector 'a mb bpb))
    (lambda (_a) 0)
    (lambda (_a) 1)
    (lambda (_a bid) (fx+ bid 1))
    (lambda (_a _bid) 0)
    (lambda (_a _bid tc) tc)
    (lambda (_a _bid) 0)
    (lambda (_a _bid sk) sk)
    (lambda (_a _bid) 0)
    (lambda (_a) 1)
    (lambda (_a) 2)
    (lambda (_a) 0)
    (lambda (_a) 0)
    (lambda (a mb) (vector 's a mb))
    (lambda (sq) sq)
    (lambda (_sq) 1)
    (lambda (_sq) 0)
    (lambda (_sq) 1)
    (lambda (_sq idx) idx)
    (lambda (ops) ops)))

(def (%mk-mock-ring id)
  (make-substrate-ring-capability
    id
    (lambda (x) (and (vector? x) (eq? (vector-ref x 0) 'r)))
    (lambda (cap) (vector 'r cap))
    (lambda (_r) 0)
    (lambda (_r _op _c _b) 1)
    (lambda (_r) 7)
    (lambda (_r) 1)
    (lambda (_r) 1)
    (lambda (ops) ops)))

(def (%mk-mock-engine id)
  (make-substrate-engine-capability
    id
    (lambda (nm) (if (string=? nm "metal") 1 0))
    (lambda (nl hd nh nkv ffn vs tpb seed) (vector 'm nl hd nh nkv ffn vs tpb seed))
    (lambda (_m) 0)
    (lambda (_m) 256)
    (lambda (m msl) (vector 'c m msl))
    (lambda (_c) 0)
    (lambda (_m _c _s pos tok _mask) (fx+ pos tok))))

(def (%mk-mock-plas id)
  (make-substrate-plas-capability id (lambda (nm ns bud) (fx+ 100 (fxquotient (fx+ nm ns) bud)))))

(def (%with-all-5-slices thunk)
  (with-substrate-host-capability (%mk-mock-host 'h1)
    (lambda ()
      (with-substrate-arena-capability (%mk-mock-arena 'a1)
        (lambda ()
          (with-substrate-ring-capability (%mk-mock-ring 'r1)
            (lambda ()
              (with-substrate-engine-capability (%mk-mock-engine 'e1)
                (lambda ()
                  (with-substrate-plas-capability (%mk-mock-plas 'p1) thunk))))))))))

(.def (SubstrateCapabilityContractSpec. @ ConformanceFunflowSpec.)
  target-name:          "substrate-capability-contract-and-dispatch-safety"
  source-path:          "std/contracts/substrate-capability.ss"
  boundary-probe-id:    "substrate-capability-contract-and-dispatch-safety:five-slice-constructor-scope-and-domain-bounds"
  concurrency-probe-id: "substrate-capability-contract-and-dispatch-safety:concurrent-8thread-scoped-five-slice-dispatch-storm"
  attack-probe-id:      "substrate-capability-contract-and-dispatch-safety:attack:forged-nonproc-slice-cross-slice-reg-or-neg-arg-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let ((mb  (cf-jint (cf-jref st "maxBlocks")))
          (rc  (cf-jint (cf-jref st "ringCapacity")))
          (nh  (cf-jint (cf-jref st "nHeads")))
          (nk  (cf-jint (cf-jref st "nKvHeads")))
          (dp  (cf-jint (cf-jref st "decodePos")))
          (tk  (cf-jint (cf-jref st "tokenId")))
          (pb  (cf-jint (cf-jref st "plasBudget"))))
      (%with-all-5-slices
        (lambda ()
          (let* ((a (substrate-cap-arena-create mb 256))
                 (s (substrate-cap-seq-create a mb))
                 (r (substrate-cap-ring-create rc))
                 (m (substrate-cap-model-create 4 (fx* nh 64) nh nk 1024 32000 16 42))
                 (c (substrate-cap-decode-ctx-create m 2048)))
            (cf-assert-true! "replay-arena" (substrate-cap-arena? a))
            (cf-assert-true! "replay-seq" (substrate-cap-seq? s))
            (cf-assert-true! "replay-ring" (substrate-cap-ring? r))
            (cf-assert-eq! "replay-decode" (substrate-cap-model-decode-step! m c s dp tk 0) (fx+ dp tk))
            (cf-assert-true! "replay-plas" (fx>= (substrate-cap-plas-bench-vs-fifo-x100 4 4 pb) 100)))))))

  boundary-check!:
  (lambda ()
    ;; 1. Constructor & predicate checks across all 5 slices
    (let ((hc (%mk-mock-host 'h))
          (ac (%mk-mock-arena 'a))
          (rc (%mk-mock-ring 'r))
          (ec (%mk-mock-engine 'e))
          (pc (%mk-mock-plas 'p)))
      (cf-assert-true! "host-pred" (and (substrate-host-capability? hc) (not (substrate-arena-capability? hc))))
      (cf-assert-true! "arena-pred" (and (substrate-arena-capability? ac) (not (substrate-ring-capability? ac))))
      (cf-assert-true! "ring-pred" (and (substrate-ring-capability? rc) (not (substrate-engine-capability? rc))))
      (cf-assert-true! "engine-pred" (and (substrate-engine-capability? ec) (not (substrate-plas-capability? ec))))
      (cf-assert-true! "plas-pred" (and (substrate-plas-capability? pc) (not (substrate-host-capability? pc))))
      ;; Reject empty provider-id & non-procedure handlers
      (cf-assert-rejects! "host-empty-id" (lambda () (%mk-mock-host '||)))
      (cf-assert-rejects! "host-nonproc"
        (lambda () (make-substrate-host-capability 'h 'bad (lambda () 1) (lambda () 1) (lambda () 1) (lambda () 1) (lambda () 1) (lambda () 1) (lambda () 1))))
      (cf-assert-rejects! "arena-empty-id" (lambda () (%mk-mock-arena '||)))
      (cf-assert-rejects! "ring-empty-id" (lambda () (%mk-mock-ring '||)))
      (cf-assert-rejects! "engine-empty-id" (lambda () (%mk-mock-engine '||)))
      (cf-assert-rejects! "plas-empty-id" (lambda () (%mk-mock-plas '||)))
      (cf-assert-rejects! "plas-nonproc" (lambda () (make-substrate-plas-capability 'p 'not-a-proc)))
      ;; Reject cross-slice registration & non-proc thunk
      (cf-assert-rejects! "cross-reg-host" (lambda () (register-substrate-host-capability! ac)))
      (cf-assert-rejects! "cross-reg-arena" (lambda () (register-substrate-arena-capability! hc)))
      (cf-assert-rejects! "cross-reg-ring" (lambda () (register-substrate-ring-capability! hc)))
      (cf-assert-rejects! "cross-reg-engine" (lambda () (register-substrate-engine-capability! hc)))
      (cf-assert-rejects! "cross-reg-plas" (lambda () (register-substrate-plas-capability! hc)))
      (cf-assert-rejects! "with-host-bad-thunk" (lambda () (with-substrate-host-capability hc 'not-a-thunk)))
      (cf-assert-rejects! "with-arena-cross" (lambda () (with-substrate-arena-capability hc (lambda () 1))))
      (cf-assert-rejects! "with-ring-cross" (lambda () (with-substrate-ring-capability hc (lambda () 1))))
      (cf-assert-rejects! "with-engine-cross" (lambda () (with-substrate-engine-capability hc (lambda () 1))))
      (cf-assert-rejects! "with-plas-cross" (lambda () (with-substrate-plas-capability hc (lambda () 1)))))

    ;; 2. Domain bounds across all 5 slices under active scoped overrides
    (%with-all-5-slices
      (lambda ()
        (cf-assert-eq! "host-backend" (substrate-cap-host-backend-kind) 1)
        (cf-assert-eq! "host-total" (substrate-cap-host-hw-total-cores) 12)
        (let* ((a (substrate-cap-arena-create 16 256))
               (s (substrate-cap-seq-create a 8))
               (r (substrate-cap-ring-create 16))
               (m (substrate-cap-model-create 4 256 4 2 512 32000 16 1))
               (c (substrate-cap-decode-ctx-create m 512)))
          (cf-assert-eq! "slab-tier" (substrate-cap-slab-set-tier! a 0 1) 1)
          (cf-assert-eq! "slab-kind" (substrate-cap-slab-set-state-kind! a 0 2) 2)
          (cf-assert-eq! "seq-write" (substrate-cap-seq-ensure-writable-block! s 0) 0)
          (cf-assert-eq! "arena-bench" (substrate-cap-arena-bench-cow-ops 4) 4)
          (cf-assert-eq! "ring-bench" (substrate-cap-ring-bench 4) 4)
          (cf-assert-eq! "backend-avail" (substrate-cap-backend-available "metal") 1)
          (cf-assert-eq! "decode-step" (substrate-cap-model-decode-step! m c s 3 9 0) 12)
          (cf-assert-true! "plas-bench" (fx>= (substrate-cap-plas-bench-vs-fifo-x100 0 8 4) 100))
          ;; Fail-closed negative/zero/indivisible domain rejections
          (cf-assert-rejects! "arena-zero-blocks" (lambda () (substrate-cap-arena-create 0 256)))
          (cf-assert-rejects! "arena-zero-bpb" (lambda () (substrate-cap-arena-create 16 0)))
          (cf-assert-rejects! "slab-neg-retain" (lambda () (substrate-cap-slab-retain! a -1)))
          (cf-assert-rejects! "slab-neg-release" (lambda () (substrate-cap-slab-release! a -1)))
          (cf-assert-rejects! "slab-neg-tier" (lambda () (substrate-cap-slab-set-tier! a 0 -1)))
          (cf-assert-rejects! "slab-neg-get-tier" (lambda () (substrate-cap-slab-get-tier a -1)))
          (cf-assert-rejects! "slab-neg-kind" (lambda () (substrate-cap-slab-set-state-kind! a 0 -1)))
          (cf-assert-rejects! "slab-neg-get-kind" (lambda () (substrate-cap-slab-get-state-kind a -1)))
          (cf-assert-rejects! "seq-zero-blocks" (lambda () (substrate-cap-seq-create a 0)))
          (cf-assert-rejects! "seq-neg-idx" (lambda () (substrate-cap-seq-ensure-writable-block! s -1)))
          (cf-assert-rejects! "arena-bench-zero" (lambda () (substrate-cap-arena-bench-cow-ops 0)))
          (cf-assert-rejects! "ring-zero-cap" (lambda () (substrate-cap-ring-create 0)))
          (cf-assert-rejects! "ring-bench-zero" (lambda () (substrate-cap-ring-bench 0)))
          (cf-assert-rejects! "backend-empty-name" (lambda () (substrate-cap-backend-available "")))
          (cf-assert-rejects! "model-zero-layers" (lambda () (substrate-cap-model-create 0 256 4 2 512 32000 16 1)))
          (cf-assert-rejects! "model-bad-gqa" (lambda () (substrate-cap-model-create 4 256 4 3 512 32000 16 1)))
          (cf-assert-rejects! "model-bad-hdim" (lambda () (substrate-cap-model-create 4 255 4 2 512 32000 16 1)))
          (cf-assert-rejects! "ctx-zero-seq" (lambda () (substrate-cap-decode-ctx-create m 0)))
          (cf-assert-rejects! "decode-neg-pos" (lambda () (substrate-cap-model-decode-step! m c s -1 9 0)))
          (cf-assert-rejects! "decode-neg-tok" (lambda () (substrate-cap-model-decode-step! m c s 0 -1 0)))
          (cf-assert-rejects! "plas-neg-mono" (lambda () (substrate-cap-plas-bench-vs-fifo-x100 -1 4 4)))
          (cf-assert-rejects! "plas-neg-short" (lambda () (substrate-cap-plas-bench-vs-fifo-x100 4 -1 4)))
          (cf-assert-rejects! "plas-zero-budget" (lambda () (substrate-cap-plas-bench-vs-fifo-x100 4 4 0)))))))

  worker-setup:
  (lambda () #t)

  worker-step!:
  (lambda (_ctx w i)
    (%with-all-5-slices
      (lambda ()
        (let* ((a (substrate-cap-arena-create 16 256))
               (s (substrate-cap-seq-create a 8))
               (m (substrate-cap-model-create 4 256 4 2 512 32000 16 w))
               (c (substrate-cap-decode-ctx-create m 512)))
          (cf-assert-eq! "conc-host" (substrate-cap-host-backend-kind) 1)
          (cf-assert-eq! "conc-decode" (substrate-cap-model-decode-step! m c s i w 0) (fx+ i w))
          (cf-assert-true! "conc-plas" (fx>= (substrate-cap-plas-bench-vs-fifo-x100 w i 4) 100))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((mb (cf-jint (cf-jref final-st "maxBlocks")))
          (dp (cf-jint (cf-jref final-st "decodePos")))
          (pb (cf-jint (cf-jref final-st "plasBudget")))
          (us (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx<= mb 0) (fx< dp 0) (fx<= pb 0))
        (cf-assert-rejects! "attack-forged-plas" (lambda () (make-substrate-plas-capability 'bad 'not-a-proc)))
        (cf-assert-rejects! "attack-cross-slice" (lambda () (register-substrate-ring-capability! (%mk-mock-host 'h))))
        (%with-all-5-slices
          (lambda ()
            (cf-assert-rejects! "attack-zero-arena" (lambda () (substrate-cap-arena-create mb 256)))
            (cf-assert-rejects! "attack-zero-plas" (lambda () (substrate-cap-plas-bench-vs-fifo-x100 4 4 pb)))))))))

(def (main . args)
  (conformance-funflow-main! SubstrateCapabilityContractSpec. args))
