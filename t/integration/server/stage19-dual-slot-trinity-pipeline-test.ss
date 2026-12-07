;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XIX-1 (ADR-0070) End-to-End True-SMP Trinity Integration Suite:
;;; Composes ALL THREE Beyond-PolyStrata runtime subsystems live across Gambit True-SMP:
;;;   1. SRFI-230 Lock-Free Packed CAS Dual-Slot Async Pipeline (`server/scheduler-plane/dual-slot-pipeline.ss`)
;;;      + Supervised Lane-A GPU Actor & Lane-B Prep/Retire Actor
;;;   2. Predictive 3-Tier Router-Lookahead MoE Strata Cache (`server/kv-tiering-plane/moe-strata-cache.ss`)
;;;      + `MoE-Lookahead-Actor`
;;;   3. Depth-Parallel Zero-Clone Speculative Tree (`server/speculative-plane/spec-tree-actors.ss`)
;;;      + 4-Worker `Spec-Tree-Actor-Pool` + SRFI-226 Deep Algebraic Effects

(import :std/test
        :std/actor
        :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/kv-tiering-plane/moe-strata-cache
        :tao3k/kontinuum/server/speculative-plane/spec-tree-actors
        :tao3k/kontinuum/server/speculative-plane/draft-provider
        :tao3k/kontinuum/server/speculative-plane/external-draft
        :tao3k/kontinuum/server/scheduler-plane/dual-slot-pipeline)

(export stage19-dual-slot-trinity-pipeline-test)

(def stage19-dual-slot-trinity-pipeline-test
  (test-suite "Stage XIX-1: Dual-Slot Async SRFI-226 x SRFI-230 x Gerbil Actor End-to-End Trinity Pipeline"
    (test-case "SRFI-230 Packed Pipeline Word Bijection (Lean Theorem 2)"
      (for-each
        (lambda (st)
          (for-each
            (lambda (slot)
              (for-each
                (lambda (ep)
                  (let ((w (pipe-pack-word st slot ep)))
                    (check (pipe-word-state w) => st)
                    (check (pipe-word-slot w)  => slot)
                    (check (pipe-word-epoch w) => ep)))
                '(0 1 42 65535)))
            '(0 1)))
        '(0 1 2 3 4)))

    (test-case "8-Wave Overlapped Dual-Slot Pipeline Composing MoE-Lookahead-Actor + 4-Actor Spec-Tree + SRFI-226 Effects"
      (let* ((eb (* 32 1024 1024))
             (strata (create-moe-strata-table 2 64 eb (* 8 eb) (* 8 eb)))
             (moe-actor (spawn-moe-lookahead-actor! strata))
             (tree-pool (spawn-spec-tree-actor-pool! 4))
             (pipe (start-dual-slot-actors! (create-dual-slot-pipeline)))
             (ovl-effects (make-atomic-fxbox 0))
             (tree-effects (make-atomic-fxbox 0))
             (branches '((1001 1002 1003 1004 1005)
                         (1101 1102 1103 1104 1105)
                         (1201 1202 1203 1204 1205))))
        (with-effect-handlers
          (make-effect-handler-table
            (cons 'dual-slot-wave-overlapped
                  (lambda (_payload ek)
                    (atomic-fxbox-fetch-add! ovl-effects 1 (memory-order relaxed))
                    (resume-effect-k! ek (void))))
            (cons 'spec-tree-ready
                  (lambda (_payload ek)
                    (atomic-fxbox-fetch-add! tree-effects 1 (memory-order relaxed))
                    (resume-effect-k! ek (void)))))
          (lambda ()
            (let ((res
                   (dual-slot-run-overlapped-waves!
                     pipe 8
                     ;; Lane-B CPU Prep: build 16-node 3-branch tree across 4 SMP Actors
                     ;; AND prefetch predicted Top-4 MoE experts via MoE-Lookahead-Actor!
                     (lambda (slot wave-idx)
                       (let* ((base-e (fx* (fxand wave-idx 3) 4))
                              (pred (vector base-e (fx+ base-e 1) (fx+ base-e 2) (fx+ base-e 3)))
                              (c-pin (moe-lookahead-prefetch-async moe-actor 0 pred)))
                         (let-values (((f max-d) (build-spec-tree-parallel! tree-pool (fx+ 100 wave-idx) branches 16)))
                           (completion-wait! c-pin)
                           (vector slot wave-idx f max-d pred))))
                     ;; Lane-A GPU Exec: verify wave hits 100% lookahead Hot experts (0 cold stalls!)
                     ;; and extract 6-token winning tree path vs 1-token linear baseline!
                     (lambda (slot payload)
                       (let* ((p-slot (vector-ref payload 0))
                              (wave-idx (vector-ref payload 1))
                              (f (vector-ref payload 2))
                              (pred (vector-ref payload 4))
                              (ts (spec-tree-frontier-tokens f))
                              (target-next (make-vector 16 7777)))
                         (check p-slot => slot)
                         (let-values (((hits stalls) (moe-strata-record-wave! strata 0 pred)))
                           (check hits => 4)
                           (check stalls => 0))
                         (let* ((first-child-tok (vector-ref ts 1))
                                (win-base (if (fx= first-child-tok 1201) 1101 1201))
                                (win-last (fx+ win-base 4)))
                           (vector-set! target-next 0 win-base)
                           (let lp ((i 1))
                             (when (fx< i 16)
                               (let ((tok (vector-ref ts i)))
                                 (cond
                                  ((and (fx>= tok win-base) (fx< tok win-last))
                                   (vector-set! target-next i (fx+ tok 1)))
                                  ((fx= tok win-last)
                                   (vector-set! target-next i (fx+ 5000 wave-idx)))))
                               (lp (fx+ i 1)))))
                         (let-values (((_win _path committed lin-acc)
                                       (spec-tree-extract-winning-path f target-next)))
                           (vector wave-idx (length committed) lin-acc pred))))
                     ;; Lane-B Retire: unpin epoch experts cleanly
                     (lambda (_slot out)
                       (moe-strata-unpin-lookahead! strata 0 (vector-ref out 3))
                       (cons (vector-ref out 1) (vector-ref out 2))))))
              (check (length res) => 8)
              ;; Every wave achieved 6 verified tokens vs 1 linear baseline (6x dominance!)
              (for-each (lambda (pair)
                          (check (car pair) => 6)
                          (check (cdr pair) => 1))
                        res)
              ;; 7 overlapped waves across 8 total waves, monotonic SRFI-230 epoch!
              (check (atomic-fxbox-ref ovl-effects (memory-order acquire)) => 7)
              (check (dual-slot-pipeline-slot-state pipe 0) => +SLOT-IDLE+)
              (check (dual-slot-pipeline-slot-state pipe 1) => +SLOT-IDLE+)
              (check (fx>= (dual-slot-pipeline-epoch pipe) 24) => #t)
              (let ((pt (dual-slot-pipeline-telemetry))
                    (ms (moe-strata-stats strata)))
                (check (fx>= (hash-ref pt "waves_completed") 8) => #t)
                (check (fx>= (hash-ref pt "overlapped_waves") 7) => #t)
                (check (hash-ref ms "lookahead_hits") => 32)
                (check (hash-ref ms "reactive_cold_stalls") => 0)))))
        ;; Zero-leak supervised teardown (Lean Theorem 5)
        (moe-strata-reclaim-unpinned! strata)
        (let ((ms (moe-strata-stats strata)))
          (check (hash-ref ms "hot_count") => 0)
          (check (hash-ref ms "warm_count") => 0)
          (check (hash-ref ms "pinned_hot") => 0))
        (stop-dual-slot-actors! pipe)
        (stop-spec-tree-actor-pool! tree-pool)
        (check (stop-moe-lookahead-actor! moe-actor) => 'stopped)))

    (test-case "Stage XIX-1B Live Full-Model CPU + Metal GPU Zero-Clone Depth-Parallel Hybrid-SSM Tree-Spec 0-ULP"
      (let ((backends (if (fx> (c-kont-metal-available) 0) '("cpu" "metal") '("cpu")))
            (tree-pool (spawn-spec-tree-actor-pool! 4)))
        (for-each
          (lambda (be)
            (let* ((m (c-kont-model-create-hybrid-ssm 4 64 4 2 1 4 16 16 4 "SSSA" 0 0 64 32 64 4 20260419))
                   (_ (c-kont-model-set-kv-dtype m 4)) ;; Q8_0 KV
                   (ar (c-kont-arena-create 64 (c-kont-model-kv-block-bytes m)))
                   (eng (c-kont-engine-create be m ar 32 64))
                   (bc (c-kont-batch-ctx-create m 32 64))
                   (s-ser (c-kont-seq-create ar 16))
                   (s-tr  (c-kont-seq-create ar 16)))
              ;; Prefill 3 tokens (pos 0,1,2) so cur_pos=3 crosses tpb=4 block boundary!
              (let plp ((p 0) (toks '(5 11 23)))
                (when (pair? toks)
                  (c-kont-batch-reset bc)
                  (c-kont-batch-push-unmasked bc s-ser p (car toks))
                  (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
                  (c-kont-batch-reset bc)
                  (c-kont-batch-push-unmasked bc s-tr p (car toks))
                  (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
                  (plp (fx+ p 1) (cdr toks))))
              ;; Serial B=1 ground truth for 6 steps (pos 3..8)
              (let* ((cur-tok 31)
                     (gt (make-vector 6 0)))
                (let slp ((k 0) (tin cur-tok))
                  (when (fx< k 6)
                    (c-kont-batch-reset bc)
                    (c-kont-batch-push-unmasked bc s-ser (fx+ 3 k) tin)
                    (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
                    (let ((nt (c-kont-batch-result-token bc 0)))
                      (vector-set! gt k nt)
                      (slp (fx+ k 1) nt))))
                ;; Build 16-node 3-branch tree in parallel across 4 True-SMP Actors
                (let* ((w0 (fxmodulo (fx+ (vector-ref gt 0) 1) 64))
                       (w1 (fxmodulo (fx+ (vector-ref gt 0) 2) 64))
                       (b0 (list w0 (fxmodulo (fx+ w0 1) 64) (fxmodulo (fx+ w0 2) 64) (fxmodulo (fx+ w0 3) 64) (fxmodulo (fx+ w0 4) 64)))
                       (b1 (list w1 (fxmodulo (fx+ w1 1) 64) (fxmodulo (fx+ w1 2) 64) (fxmodulo (fx+ w1 3) 64) (fxmodulo (fx+ w1 4) 64)))
                       (b2 (list (vector-ref gt 0) (vector-ref gt 1) (vector-ref gt 2) (vector-ref gt 3) (vector-ref gt 4)))
                       (acc-s32 (make-s32vector 16 0)))
                  (let-values (((f max-d) (build-spec-tree-parallel! tree-pool cur-tok (list b0 b1 b2) 16)))
                    (check max-d => 5)
                    (let-values (((n-acc win-n _lin-a)
                                  (spec-tree-verify-frontier! eng bc s-tr 3 f 1 acc-s32)))
                      (check n-acc => 6)
                      (check (fx> win-n 0) => #t)
                      (let clp ((k 0))
                        (when (fx< k 6)
                          (check (s32vector-ref acc-s32 k) => (vector-ref gt k))
                          (clp (fx+ k 1))))))
                  ;; Post-commit 0-ULP follow-up decode (pos 9, 10, 11): exact token & FNV-64 logits hash parity!
                  (let flp ((k 0) (ts (vector-ref gt 5)) (tt (s32vector-ref acc-s32 5)))
                    (when (fx< k 3)
                      (c-kont-batch-reset bc)
                      (c-kont-batch-push-unmasked bc s-ser (fx+ 9 k) ts)
                      (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
                      (let ((ns (c-kont-batch-result-token bc 0))
                            (hs (c-kont-engine-batch-logits-fnv64 eng 0)))
                        (c-kont-batch-reset bc)
                        (c-kont-batch-push-unmasked bc s-tr (fx+ 9 k) tt)
                        (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
                        (let ((nt (c-kont-batch-result-token bc 0))
                              (ht (c-kont-engine-batch-logits-fnv64 eng 0)))
                          (check nt => ns)
                          (check ht => hs)
                          (flp (fx+ k 1) ns nt)))))))
              (c-kont-seq-release-all s-tr)
              (c-kont-seq-release-all s-ser)
              (c-kont-batch-ctx-destroy bc)
              (c-kont-engine-destroy eng)
              (c-kont-arena-destroy ar)
              (c-kont-model-destroy m)))
          backends)
        (stop-spec-tree-actor-pool! tree-pool)))

    (test-case "Stage XXI-1 (ADR-0071 Step 1) BUG D Unwind/State-Guard & Live Hook Custody"
      (let* ((p (start-dual-slot-actors! (create-dual-slot-pipeline)))
             (pa (:- (dual-slot-pipeline-lane-a-peer p) Peer))
             (pb (:- (dual-slot-pipeline-lane-b-peer p) Peer))
             (before-unwinds (hash-ref (dual-slot-pipeline-telemetry) "aborted_unwinds")))
        ;; Out-of-order retire on IDLE slot must fail closed IMMEDIATELY & keep actor alive!
        (let ((r1 (actor-call pb ['retire-slot 0 (lambda (_s r) r)]
                              proto:/kontinuum-dual-slot timeout: 5.0)))
          (check (and (pair? r1) (eq? (car r1) 'dual-slot-error)) => #t))
        (check (dual-slot-pipeline-slot-state p 0) => +SLOT-IDLE+)
        ;; Exception inside gpu-fn must reply immediately, unwind slot 0 -> IDLE, & keep Lane-A alive!
        (check (actor-call pb ['prep-slot 0 0 (lambda (_s _k) 'ok)]
                           proto:/kontinuum-dual-slot timeout: 5.0) => 'ok)
        (check (dual-slot-pipeline-slot-state p 0) => +SLOT-READY+)
        (let ((r2 (actor-call pa ['gpu-exec 0 (lambda (_s _pl) (error "boom"))]
                              proto:/kontinuum-dual-slot timeout: 5.0)))
          (check (and (pair? r2) (eq? (car r2) 'dual-slot-error)) => #t))
        (check (dual-slot-pipeline-slot-state p 0) => +SLOT-IDLE+)
        (check (fx>= (hash-ref (dual-slot-pipeline-telemetry) "aborted_unwinds")
                     (fx+ before-unwinds 1)) => #t)
        ;; Subsequent wave proves both actors survived and slot 0 is completely reusable!
        (check (dual-slot-run-overlapped-waves!
                 p 2
                 (lambda (_s k) (fx+ k 10))
                 (lambda (_s pl) (fx* pl 2))
                 (lambda (_s out) out))
               => '(20 22))
        (stop-dual-slot-actors! p)
        ;; Zero-hop live scheduler SRFI-230 hooks cycle cleanly + expose hot_path_wired=#t
        (let ((lp (ensure-default-dual-slot-pipeline!)))
          (check (dual-slot-live-begin! lp 0) => #t)
          (check (dual-slot-live-exec! lp 0 #f) => #t)
          (check (dual-slot-live-begin! lp 1) => #t)
          (check (dual-slot-live-exec! lp 1 #t) => #t)
          (check (dual-slot-live-retire! lp 0) => #t)
          (check (dual-slot-live-retire! lp 1) => #t)
          (check (dual-slot-pipeline-slot-state lp 0) => +SLOT-IDLE+)
          (check (dual-slot-pipeline-slot-state lp 1) => +SLOT-IDLE+)
          (check (hash-ref (dual-slot-pipeline-telemetry) "hot_path_wired") => #t)
          (shutdown-default-dual-slot-pipeline!))))

    (test-case "Stage XXI-1 (ADR-0071 Step 1) Unified SpecFrontier Sparse S=4 + BUG A/B/C 0-ULP"
      (check (c-kont-verify-spec-frontier-0ulp "cpu") => 1)
      (when (fx> (c-kont-metal-available) 0)
        (check (c-kont-verify-spec-frontier-0ulp "metal") => 1)))

    (test-case "Stage XXI-2 (ADR-0071 Step 2) DraftProvider, Mixed-Depth T=1<->T=3 & Live MoE Strata"
      (check (c-kont-verify-spec-frontier-step2-0ulp "cpu") => 1)
      (when (fx> (c-kont-metal-available) 0)
        (check (c-kont-verify-spec-frontier-step2-0ulp "metal") => 1))
      ;; Cold SelfSpecTopKTree produces non-trivial multi-branch SpecFrontier (zero extra RAM)
      (let* ((m (c-kont-model-create-hybrid-ssm 4 64 4 2 1 4 16 16 4 "SSSA" 0 0 64 32 64 4 20261206))
             (_ (check (c-kont-model-attach-synthetic-looped-adapter m 1 3 4 3 4 4 4 8.0 1 0.5 0 8822) => 1))
             (ar (c-kont-arena-create 64 (c-kont-model-kv-block-bytes m)))
             (eng (c-kont-engine-create (if (fx> (c-kont-metal-available) 0) "metal" "cpu") m ar 16 32))
             (bc (c-kont-batch-ctx-create m 16 32))
             (seq (c-kont-seq-create ar 16))
             (f (create-spec-tree-frontier 7 16)))
        (c-kont-batch-reset bc)
        (c-kont-batch-push-unmasked bc seq 0 5)
        (check (c-kont-engine-batch-exec eng bc 1 1) => 1)
        (let-values (((nb added) (propose-self-spec-topk-tree-frontier! eng m bc seq 1 7 3 3 -1 1 f)))
          (check nb => 3)
          (check added => 9) ;; 3 branches x depth 3 = 9 drafted nodes on a COLD prompt!
          (check (spec-tree-finalize! f) => 3)
          (check (c-kont-model-loop-passes m) => 3))
        (c-kont-seq-release-all seq)
        (check (c-kont-arena-live-blocks ar) => 0)
        (c-kont-batch-ctx-destroy bc)
        (c-kont-engine-destroy eng)
        (c-kont-arena-destroy ar)
        (c-kont-model-destroy m))
      ;; BUG G: MoE lookahead actor handles bad message with error reply & stays alive!
      (let* ((tbl (create-moe-strata-table 2 8 4096 (* 8 4096) (* 8 4096)))
             (act (spawn-moe-lookahead-actor! tbl)))
        (let ((bad (actor-call act ['prefetch-lookahead 'not-a-fixnum '#(0)]
                               proto:/kontinuum-moe-lookahead timeout: 5.0)))
          (check (and (pair? bad) (eq? (car bad) 'moe-strata-error)) => #t))
        ;; Actor survived and serves next prefetch cleanly!
        (check (actor-call act ['prefetch-lookahead 0 '#(1 2)]
                           proto:/kontinuum-moe-lookahead timeout: 5.0) => 2)
        (check (actor-call act ['unpin-lookahead 0 '#(1 2)]
                           proto:/kontinuum-moe-lookahead timeout: 5.0) => 'ok)
        (check (stop-moe-lookahead-actor! act) => 'stopped))
      ;; External DraftProvider registration round-trip & live MoE telemetry flag
      (let ((p (make-draft-provider 'tiny-ext 'external (lambda (_st _rq _cp _mw _mb _f) (values 0 0)))))
        (register-external-draft-provider! p)
        (check (hash-ref (draft-provider-telemetry) "external_registered") => "tiny-ext")
        (unregister-external-draft-provider!)
        (check (hash-ref (draft-provider-telemetry) "external_registered") => #f))
      (check (hash-ref (moe-strata-live-telemetry #f) "hot_path_wired") => #t))

    (test-case "Stage XXI-3: BUG H native F32/F16/Q8_0 zero-clone SSM tree + stateful ExternalTinyDraft guard"
      ;; Native zero-clone d_k=d_v=128 SSM spec-tree parity vs branch-chain oracle
      ;; (CPU F32; Metal F32 + F16 + Q8_0 decoupled slabs, depth-3 win + partial rollback + 0 leak).
      (check (c-kont-verify-spec-frontier-step3-q8-tree-0ulp "cpu") => 1)
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-verify-spec-frontier-step3-q8-tree-0ulp "metal") => 1))
      ;; Fail-closed vocab/EOS compatibility guard (Lean Thm 1: Qwen2.5 151936 != Qwen3.5 248320).
      (check (external-draft-compatible? 151936 151936 151645 151645) => #t)
      (check (external-draft-compatible? 151936 151936 151645 -1) => #t)
      (check (external-draft-compatible? 248320 151936 248044 151645) => #f)
      (check (external-draft-compatible? 151936 151936 151645 999) => #f)
      (check (external-draft-compatible? 0 0 -1 -1) => #f)
      ;; Live synthetic draft handle attach / reject / zero-leak shutdown round-trip.
      (let ((dm (c-kont-model-create-hybrid-ssm 2 32 4 2 1 4 8 8 4 "SA" 0 0 64 32 48 4 4242)))
        (check (not (not dm)) => #t)
        (check (attach-external-draft-handle! dm "bad-vocab" "cpu" 999 -1 -1 32 64 8 1 1 #f) => #f)
        (check (external-draft-active?) => #f)
        (check (attach-external-draft-handle! dm "ok-draft" "cpu" 48 2 2 32 64 8 2 1 #f) => #t)
        (check (external-draft-active?) => #t)
        (check (hash-ref (draft-provider-telemetry) "external_registered") => "external-tiny-draft")
        (let ((tm (external-draft-telemetry)))
          (check (hash-ref tm "attached") => #t)
          (check (hash-ref tm "hot_path_wired") => #t)
          (check (hash-ref tm "vocab_size") => 48)
          (check (hash-ref tm "branch_k") => 2)
          (check (hash-ref tm "live_draft_seqs") => 0)
          (check (hash-ref tm "live_draft_slabs") => 0))
        (shutdown-external-draft!)
        (check (external-draft-active?) => #f)
        (check (hash-ref (draft-provider-telemetry) "external_registered") => #f)
        (c-kont-model-destroy dm)))

    (test-case "Stage XXI-4: zero-capture abort-effect isolation, adaptive draft, and native MTPHead"
      ;; Lean Thm 6: nested zero-capture abort-effect-handler token isolation.
      (let* ((inner-ran? #f)
             (outer-val
             (with-effect-handlers
               (make-effect-handler-table
                 (cons 'outer-abort (make-abort-effect-handler (lambda (x) (list 'outer x)))))
               (lambda ()
                 (with-effect-handlers
                   (make-effect-handler-table
                     (cons 'inner-abort (make-abort-effect-handler (lambda (x) (set! inner-ran? #t) (list 'inner x)))))
                   (lambda ()
                     (perform! 'outer-abort 99)
                     'unreachable)
                   'stage21-4-inner))
               'stage21-4-outer)))
        (check outer-val => '(outer 99))
        (check inner-ran? => #f))
      (check (with-effect-handlers
               (make-effect-handler-table
                 (cons 'inner-abort (make-abort-effect-handler (lambda (x) (fx+ x 1)))))
               (lambda () (perform! 'inner-abort 41) 0)
               'stage21-4-one)
             => 42)
      ;; Lean Thm 1: adaptive-draft-step bounds & recovery probe liveness.
      (let-values (((w cd) (adaptive-draft-step 5 2 4 0 6000 2500 #f)))
        (check w => 5) (check cd => 0))
      (let-values (((w cd) (adaptive-draft-step 5 2 4 0 3500 2500 #f)))
        (check w => 2) (check cd => 0))
      (let-values (((w cd) (adaptive-draft-step 5 2 4 0 1500 2500 #f)))
        (check w => 0) (check cd => 4))
      (let-values (((w cd) (adaptive-draft-step 5 2 4 3 1500 2500 #f)))
        (check w => 0) (check cd => 2))
      (let-values (((w cd) (adaptive-draft-step 5 2 4 0 1500 2500 #t)))
        (check w => 2) (check cd => 0))
      ;; Lean Thm 4: confidence-adaptive SelfSpecTopKTree branch pruning.
      (check (adaptive-topk-branch-k 3 0.70) => 1)
      (check (adaptive-topk-branch-k 3 0.40) => 2)
      (check (adaptive-topk-branch-k 3 0.15) => 3)
      (check (adaptive-topk-branch-k 1 0.05) => 1)
      ;; Lean Thm 5: native MTPHead FFI + propose-mtp-head-frontier! fail-closed & deterministic.
      (let* ((mm (c-kont-model-create-hybrid-ssm 2 32 4 2 1 4 8 8 4 "SA" 0 0 64 32 48 4 7788))
             (b1 (make-s32vector 4 -1))
             (b2 (make-s32vector 4 -1)))
        (check (c-kont-model-has-mtp-head mm) => 0)
        (check (c-kont-model-mtp-propose-s32 mm #f 5 3 -1 b1) => 0)
        (check (c-kont-model-attach-synthetic-mtp-head mm 7788) => 1)
        (check (c-kont-model-has-mtp-head mm) => 1)
        (check (c-kont-model-mtp-propose-s32 mm #f 5 3 -1 b1) => 3)
        (check (c-kont-model-mtp-propose-s32 mm #f 5 3 -1 b2) => 3)
        (check (s32vector-ref b1 0) => (s32vector-ref b2 0))
        (check (and (fx>= (s32vector-ref b1 0) 0) (fx< (s32vector-ref b1 0) 48)) => #t)
        (check (c-kont-model-mtp-propose-s32 mm #f 48 3 -1 b1) => 0)
        (let ((f (create-spec-tree-frontier 5 8)))
          (let-values (((nb added) (propose-mtp-head-frontier! mm 5 3 -1 f)))
            (check nb => 1)
            (check added => 3)
            (check (spec-tree-finalize! f) => 3)))
        ;; Private decode DAG installed on ExternalTinyDraft handle & telemetry exposed.
        (check (attach-external-draft-handle! mm "dag-draft" "cpu" 48 -1 -1 32 64 8 1 1 #f) => #t)
        (let ((tm (external-draft-telemetry)))
          (check (hash-ref tm "dag_installed") => #t)
          (check (hash-key? tm "early_stops") => #t)
          (check (hash-key? tm "cooldown_skips") => #t)
          (check (hash-key? tm "probe_waves") => #t))
        (record-external-draft-feedback! "nonexistent-req" 3 1 25.0)
        (shutdown-external-draft!)
        (c-kont-model-destroy mm)))))
