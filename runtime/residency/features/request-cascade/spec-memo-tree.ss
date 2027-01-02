;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Algebraic Speculative Memo-Tree & Dual-Custody Attention-Sink Delta KV
;;; Paging (`runtime/residency/features/request-cascade/spec-memo-tree.ss`, Levers H19 & H20a).
;;;
;;; Generalizes Round 11's `H17` exact single-flight coalescing to *near-duplicate*
;;; multi-agent / coding-edit / `<think>` turns: extracts longest/freshest verified
;;; continuation draft spans `W in [1..63]` in sub-microsecond O(1) time (0 GPU
;;; draft FLOPs), clamps `W` against `C1` MoE DRAM thrashing, verifies against
;;; the target model oracle with provable `0.0000%` output decay (`Audit0ULP`),
;;; purges dirty zones atomically on bi-temporal retraction, and exposes a
;;; 1-RTT Bit-30 opcode-15 (`DRAFT_GRAFT`, `32..284 B`) remote actor.
;;;
;;; Zero direct FFI imports (layers cleanly over `offheap-data-lane`).
;;; Grounded in `ActorSpecMemoTreeAndSinkPagingSafety.lean` (10/10) & CBMC (8/8).

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/runtime/residency/mesh-residency-governor
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export +smt-st-miss+
        +smt-st-hit+
        spec-memo-graft-adaptive!
        spec-memo-verify-step
        kv-sink-paging-report
        spec-memo-actor
        spec-memo-actor?
        spawn-spec-memo-actor!
        stop-spec-memo-actor!
        remote-spec-memo-graft!
        spec-memo-pressure-suppressions
        spec-memo-teardown-fault-count
        reset-spec-memo-teardown-fault-count!)

(def +smt-st-miss+ 0)
(def +smt-st-hit+  1)
(def *smt-pressure-suppressions* (make-atomic-fxbox 0))
(def %spec-memo-teardown-faults (make-atomic-fxbox 0))
(def (spec-memo-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %spec-memo-teardown-faults (memory-order acquire)))
(def (reset-spec-memo-teardown-fault-count!) => :void
  (atomic-fxbox-set! %spec-memo-teardown-faults 0 (memory-order release)) (void))
(def (%spec-memo-teardown-step! thunk) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %spec-memo-teardown-faults 1 (memory-order relaxed))
      (void))
    (lambda () (thunk) (void))))

(def (spec-memo-pressure-suppressions) => :fixnum
  (atomic-fxbox-ref *smt-pressure-suppressions* (memory-order acquire)))

;; Graft up to `req-w` (`<= 63`) verified draft tokens, applying live residency
;; antitone contraction (`W -> 16 -> 4 -> 0`) plus the CBMC-verified
;; `C1` MoE DRAM envelope clamp when `is-moe?` is `#t`.
(def (spec-memo-graft-adaptive! (idx : spec-memo-index) model-digest (quant-mode : :fixnum)
                                tail4-u32
                                req-w: (req-w : :fixnum := +smt-max-draft+)
                                is-moe?: (is-moe? : :boolean := #f)
                                b-shared: (b-shared 1200)
                                b-expert: (b-expert 65)
                                uniq-exp: (uniq-exp : :fixnum := 16)
                                k-exp: (k-exp : :fixnum := 8)
                                exp-accept: (exp-accept : :fixnum := 4)
                                out-u32: (out-opt :? :t := #f))
  (let-values (((adm? madm? plvl) (mesh-residency-state)))
    (let ((eff-req-w (mesh-residency-effective-draft-w
                       (fxmin req-w +smt-max-draft+) adm? madm? plvl)))
      (if (fx<= eff-req-w 0)
        (begin
          (atomic-fxbox-fetch-add! *smt-pressure-suppressions* 1 (memory-order relaxed))
          (mesh-residency-governor-record-spec-memo-suppression!)
          (values 0 (or out-opt (make-u32vector 0))))
        (let-values (((avail ov) (spec-memo-graft! idx model-digest quant-mode tail4-u32
                                                   eff-req-w out-opt)))
          (if (fx= avail 0)
            (values 0 ov)
            (let ((w (spec-memo-choose-draft-len eff-req-w avail is-moe? b-shared b-expert
                                                 uniq-exp k-exp exp-accept)))
              (values w ov))))))))

;; Exact greedy speculative verification oracle matching Lean 4 Thm 1:
;; `target-u32` contains the target model's greedy logits-argmax for positions
;; `0..draft-len` (`draft-len + 1` entries, including the bonus/correction token).
;; Returns `(values accepted-count emitted-u32vector)` — bit-identical to serial greedy!
(def (spec-memo-verify-step draft-u32 (draft-len : :fixnum) target-u32)
  (let* ((acc (spec-memo-verify-greedy-count draft-u32 target-u32 draft-len))
         (out-n (fx+ acc 1))
         (emitted (make-u32vector out-n)))
    (do ((i 0 (fx+ i 1))) ((fx= i acc))
      (u32vector-set! emitted i (u32vector-ref draft-u32 i)))
    (u32vector-set! emitted acc (u32vector-ref target-u32 acc))
    (values acc emitted)))

;; H20a: Dual-custody Attention-Sink Delta KV Paging summary report.
;; Under `audit-0ulp? = #t`, `middle-quant` is strictly `0` (`C4 x C2` invariant).
(def (kv-sink-paging-report (total-pages : :fixnum)
                            sink-pages: (ws : :fixnum := 4)
                            tail-pages: (wt : :fixnum := 64)
                            audit-0ulp?: (audit? : :boolean := #t)
                            fp-page-bytes: (fp-b : :fixnum := 16384)
                            quant-page-bytes: (q-b : :fixnum := 4096)) => :list
  (let-values (((s mf mq t) (kv-plan-sink-paging total-pages ws wt audit?)))
    (let* ((raw-b  (* total-pages fp-b))
           (wire-b (+ (* (+ s mf t) fp-b) (* mq q-b)))
           (ratio  (if (> wire-b 0) (/ (exact->inexact raw-b) (exact->inexact wire-b)) 1.0)))
      `((total-pages . ,total-pages)
        (sink-pages . ,s)
        (middle-fp16 . ,mf)
        (middle-quant . ,mq)
        (tail-pages . ,t)
        (audit-0ulp . ,audit?)
        (raw-bytes . ,raw-b)
        (wire-bytes . ,wire-b)
        (compression-x . ,ratio)))))

;; --- Cross-Node Bit-30 Opcode-15 (`DRAFT_GRAFT`, 32..284 B) Responder Actor ---

(defstruct spec-memo-actor
  ((ehost      : ensemble-actor-host)
   (actor-name : :string)
   (index      : spec-memo-index)
   (scratch    : :t) ;; reusable 63-u32 output buffer (0 per-request alloc!)
   (thread     : :t)
   (closed-b   : :t))
  final: #t)

(def (%handle-dg-msg! (a : spec-memo-actor) (idx : spec-memo-index) (msg : :vector))
  (let* ((pl   (:- (fast-rpc-payload msg) :vector))
         (md   (dg-frame-model-digest pl))
         (zm   (dg-frame-zone-mask pl))
         (kt   (dg-frame-fact-kt pl))
         (qm   (dg-frame-quant-mode pl))
         (mw   (dg-frame-max-w pl))
         (tail (dg-frame-toks pl))
         (seq  (fast-rpc-seqno msg)))
    (if (fx< (u32vector-length tail) 4)
      (ensemble-host-reply-fast-rpc!
        a.ehost msg
        (encode-fast-rpc-draft-graft "" md zm kt qm +smt-st-miss+ mw #f 0 seq +frpc-flag-reply+))
      ;; Zero-GPU read-only memo index serving using pre-allocated `a.scratch`:
      ;; 100% breaker-immune (`zero-gpu-metadata-bypass`).
      (let-values (((got ov) (spec-memo-graft! idx md qm tail mw a.scratch)))
        (mesh-residency-governor-record-zero-gpu-bypass!)
        (ensemble-host-reply-fast-rpc!
          a.ehost msg
          (encode-fast-rpc-draft-graft "" md zm kt qm
                                       (if (fx> got 0) +smt-st-hit+ +smt-st-miss+)
                                       mw ov got seq +frpc-flag-reply+))))))

(def (spawn-spec-memo-actor! (ehost : ensemble-actor-host)
                             (index : spec-memo-index)
                             actor-name: (aname : :string := "kontinuum-spec/graft"))
  => spec-memo-actor
  (let* ((a (make-spec-memo-actor ehost aname index (make-u32vector +smt-max-draft+ 0)
                                  #f (make-atomic-fxbox 0)))
         (ah (ensemble-host-actor-host ehost))
         (rdy (make-completion 'smt-act-rdy))
         (th (spawn-actor
               (lambda ()
                 (actor-local-state)
                 (parameterize ((current-actor-host ah))
                   (ActorHost-register! ah aname)
                   (completion-try-post! rdy #t)
                   (let ((handle-msg!
                          (lambda (msg)
                            (when (and (fast-rpc-message? msg)
                                       (fx= (fast-rpc-opcode msg) +frpc-op-draft-graft+)
                                       (fx= (fast-rpc-flags msg) +frpc-flag-req+))
                              (%handle-dg-msg! a index msg)))))
                     (let lp ()
                       (let ((msg (mailbox-take-deadline! #f)))
                         (unless (eq? msg 'stop)
                           (handle-msg! msg)
                           (let burst ()
                             (let ((m2 (mailbox-take-nonblocking!)))
                               (cond
                                ((eq? m2 mailbox-empty) (lp))
                                ((eq? m2 'stop) (void))
                                (else
                                 (handle-msg! m2)
                                 (burst)))))))))))
               '() (list 'kont-smt-graft aname) #f)))
    (completion-wait! rdy)
    (set! (spec-memo-actor-thread a) th)
    a))

(def (stop-spec-memo-actor! (a : spec-memo-actor)) => :void
  (when (fx= (atomic-fxbox-swap! a.closed-b 1 (memory-order acquire-release)) 0)
    (when a.thread
      (%spec-memo-teardown-step! (lambda () (thread-send-fast! a.thread 'stop)))
      (%spec-memo-teardown-step! (lambda () (host-thread-join! a.thread 2.0)))))
  (void))

;; Remote 1-RTT 0-GPU-FLOP draft graft over Lane-0 mTLS (48B REQ -> 32..284B REPLY).
;; Returns `(values hit? toks-u32)`.
(def (remote-spec-memo-graft! (ehost : ensemble-actor-host) (peer-did : :string)
                              model-digest (quant-mode : :fixnum) tail4-u32
                              max-w: (max-w : :fixnum := +smt-max-draft+)
                              actor-name: (aname : :string := "kontinuum-spec/graft"))
  (let-values (((adm? madm? plvl) (mesh-residency-state)))
    (let ((eff-w (mesh-residency-effective-draft-w
                   (fxmin max-w +smt-max-draft+) adm? madm? plvl)))
      (if (fx<= eff-w 0)
        (begin
          (atomic-fxbox-fetch-add! *smt-pressure-suppressions* 1 (memory-order relaxed))
          (mesh-residency-governor-record-spec-memo-suppression!)
          (values #f (make-u32vector 0)))
        (let ((rep (ensemble-host-call-fast-rpc!
                     ehost peer-did
                     (lambda (sq)
                       (encode-fast-rpc-draft-graft aname model-digest 0 0 quant-mode 0
                                                    eff-w tail4-u32 4
                                                    sq +frpc-flag-req+)))))
          (unless (and (fast-rpc-message? rep)
                       (fx= (fast-rpc-opcode rep) +frpc-op-draft-graft+))
            (error "draft-graft transport failure" peer-did rep))
          (let ((pl (:- (fast-rpc-payload rep) :vector)))
            (values (fx= (dg-frame-status pl) +smt-st-hit+) (dg-frame-toks pl))))))))
