;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Apple Metal Adapter for the Backend-Agnostic `WaveActuator.` Protocol
;;; (`runtime/decode/metal-wave-actuator.ss`, ADR-0154, REQ-MPLAT-3).
;;;
;;; Isolates all `c-kont-mtl-graph-*` FFI bindings out of `continuation-batch.ss`
;;; and `engine.ss`. Peer backends (CUDA, ROCm, Ascend CANN, Vulkan, CPU SIMD)
;;; provide drop-in adapters implementing the exact same `WaveActuator.` POO
;;; protocol with zero changes to the Scheme schedulers or PLAS-CJK planner.

(import (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/csrc/ffi-mtl-graph
        "platform-profile.ss"
        "continuation-batch.ss"
        "graph-dispatch-encoder.ss")

(export
  make-metal-tape-encoder
  make-metal-wave-actuator
  make-metal-continuation-forward-fn
  metal-process-major-page-faults)

(def (make-metal-tape-encoder graph (policy DispatchPolicy.))
  (new-graph-tape-encoder
    (c-kont-mtl-graph-op-count graph)
    (lambda (idx out) (c-kont-mtl-graph-read-op graph idx out))
    (lambda (lib fn sk ht tt hb b64) (c-kont-mtl-graph-resolve-pso graph lib fn sk ht tt hb b64))
    (lambda (tape nd mr) (c-kont-mtl-graph-submit-tape graph tape nd mr))
    (lambda (ws4) (c-kont-mtl-graph-wave-state graph ws4))
    policy))

(def (metal-process-major-page-faults)
  (let ((v (c-kont-mtl-process-majflt)))
    (if (< v 0) 0 v)))

(register-process-majflt-probe! metal-process-major-page-faults)

(def (make-metal-wave-actuator graph (profile UnifiedAmxProfile.) (policy DispatchPolicy.))
  (let ((bid (.@ profile backend-id))
        (tenc (make-metal-tape-encoder graph policy)))
    (make-custom-wave-actuator
      profile
      (.o
        tape-encoder:      tenc
        .op-count:         (lambda () (c-kont-mtl-graph-op-count graph))
        .op-kind:          (lambda (idx) (c-kont-mtl-graph-op-kind graph idx))
        .pos:              (lambda () (c-kont-mtl-graph-pos graph))
        .set-pos!:         (lambda (np) (c-kont-mtl-graph-set-pos graph np))
        .max-seq:          (lambda () (c-kont-mtl-graph-max-seq graph))
        .has-recurrent?:   (lambda () (= 1 (c-kont-mtl-graph-has-recurrent graph)))
        .begin-wave!:      (lambda (toks n save-rec plan-u8 _epoch)
                             (c-kont-mtl-graph-begin-wave graph toks n save-rec plan-u8))
        ;; Unified zero-copy UMA: H2D DMA staging is an immediate 0-byte ticket!
        .stage-h2d!:       (lambda (_toks _n _plan-u8 epoch)
                             (make-wave-ticket bid 0 epoch))
        .poll-dma:         (lambda (dma-tk expected-epoch)
                             (ticket-matches-actuator? dma-tk bid expected-epoch))
        .wait-dma!:        (lambda (dma-tk expected-epoch)
                             (let ((v (ticket-matches-actuator? dma-tk bid expected-epoch)))
                               (if (= v +ticket-completed+) 0 v)))
        .submit-op-range!: (lambda (lo hi bn bp lm akb epoch)
                             (let ((raw (graph-tape-submit-range! tenc lo hi bn bp lm akb)))
                               (make-wave-ticket bid raw epoch)))
        .poll-ticket:      (lambda (tk expected-epoch)
                             (let ((v (ticket-matches-actuator? tk bid expected-epoch)))
                               (if (= v +ticket-completed+)
                                 (c-kont-mtl-graph-poll-ticket graph (wave-ticket-slot-id tk))
                                 v)))
        .wait-ticket!:     (lambda (tk expected-epoch)
                             (let ((v (ticket-matches-actuator? tk bid expected-epoch)))
                               (if (= v +ticket-completed+)
                                 (c-kont-mtl-graph-wait-ticket graph (wave-ticket-slot-id tk))
                                 v)))
        .release-tickets!: (lambda () (c-kont-mtl-graph-release-tickets graph))
        .end-wave!:        (lambda (bn lm adv out-preds meta4)
                             (c-kont-mtl-graph-end-wave graph bn lm adv out-preds meta4))
        .compact-kv-plan!: (lambda (plan-u8) (c-kont-mtl-graph-compact-kv-plan graph plan-u8))
        .recur-snapshot!:  (lambda () (c-kont-mtl-graph-recur-snapshot graph))
        .recur-restore!:   (lambda () (c-kont-mtl-graph-recur-restore graph))
        .recur-replay!:    (lambda (na) (c-kont-mtl-graph-recur-replay graph na))
        .step!:            (lambda (tok temp seed meta4)
                             (c-kont-mtl-graph-step graph tok (exact->inexact temp) seed meta4))))))

(def (make-metal-continuation-forward-fn graph _has-rec?
                                         (scheduler-proto #f)
                                         (aux-thunk-box #f)
                                         (require-0ulp? #f)
                                         (profile UnifiedAmxProfile.))
  (make-continuation-forward-fn
    (make-metal-wave-actuator graph profile)
    scheduler-proto
    aux-thunk-box
    require-0ulp?
    profile))
