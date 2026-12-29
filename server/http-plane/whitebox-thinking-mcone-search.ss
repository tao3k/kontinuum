;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/whitebox-thinking-mcone-search
;;; Plane:     Server.HttpPlane (Pure-Scheme Online HTTP Action Handlers for
;;;            Zero-Seed Multi-Root Search and POO Policy-Driven Multi-Root
;;;            Depth-2 Speculative Tree Expansion; `< 160 LOC`, zero C/FFI).

(import (only-in :clan/poo/object .cc)
        :tao3k/kontinuum/models/mtl-graph/func
        :tao3k/kontinuum/models/mtl-graph/session-lineage
        :tao3k/kontinuum/models/mtl-graph/mcone-autonomous-search
        :tao3k/kontinuum/models/mtl-graph/mcone-zero-seed-frontier
        :tao3k/kontinuum/models/mtl-graph/features/mcone/interface)

(export
  handle-http-mcone-zero-seed-search!
  handle-http-mcone-speculative-multi-root!
  reset-http-mcone-streams!)

(declare (block) (standard-bindings) (extended-bindings))

(def %http-mcone-streams (make-hash-table))

(def (reset-http-mcone-streams!)
  (hash-clear! %http-mcone-streams)
  (void))

(def (%get-or-create-http-stream! sid reset? seeds)
  (let ((existing (hash-get %http-mcone-streams sid)))
    (cond
     ((and (mcone-stream-state? existing) (not reset?)) existing)
     ((mcone-stream-state? existing)
      (mcone-stream-reset! existing seed-tokens: seeds))
     (else
      (when (fx>= (hash-length %http-mcone-streams) 32)
        (hash-clear! %http-mcone-streams))
      (let ((st (new-mcone-stream-state seed-tokens: seeds)))
        (hash-put! %http-mcone-streams sid st)
        st)))))

;; Action: `"mcone_zero_seed_search"` (zero-seed multi-root `M-Cone` forest
;; promotion with cross-round live UMA frontier forwarding, opt-in lazy
;; copy-on-repulsion checkpointing, compaction PSO pre-warm & Lean 4 digests).
(def (handle-http-mcone-zero-seed-search! pl meta sess mcone-zs-fn record-probe!)
  (let* ((nr     (as-fixnum-or  (hash-get-default pl "rounds") 2))
         (bw     (as-fixnum-or  (hash-get-default pl "beam_width") 8))
         (mrep   (as-fixnum-or  (hash-get-default pl "max_repulsions") 2))
         (slay   (as-fixnum-or  (hash-get-default pl "steer_layer") 16))
         (alpha  (as-flonum-or  (hash-get-default pl "repulsion_alpha") 1.5))
         (gamma  (as-flonum-or  (hash-get-default pl "gamma") 0.5))
         (rpen   (as-flonum-or  (hash-get-default pl "rep_penalty") 1.5))
         (wrow   (as-fixnum-or  (hash-get-default pl "warm_row_idx") 0))
         (awarm? (not (eq? (hash-get-default pl "allow_warm_entry") #f)))
         (lazy?  (eq? (hash-get-default pl "lazy_checkpoint") #t))
         (prew?  (eq? (hash-get-default pl "prewarm_compaction") #t))
         (excl   (let ((e (hash-get-default pl "exclude_tokens"))) (if (list? e) e '())))
         (t-unit (as-flonum-or  (hash-get-default pl "unit_wave_ms") 20.17)))
    (cond
     ((or (fx< nr 1) (fx< bw 2) (fx> bw 16))
      (hash-put-alist! meta `(("admitted" . #f) ("rounds" . ,nr) ("beam_width" . ,bw)
                              ("reason" . "invalid_zero_seed_search_params")))
      (values #t "" "invalid_zero_seed_search_params" 0 0 0 meta))
     ((or (procedure? mcone-zs-fn) (mtl-graph-session-vector? sess))
      (let-values (((rc r-exec r-cert warm? tot-s fwd-s rep-s sp fp tcomm ctoks ltok rep-u bloat rb? digs tel tot-ms)
                    (if (procedure? mcone-zs-fn)
                      (mcone-zs-fn nr bw mrep alpha awarm?)
                      (mtl-graph-session-zero-seed-mcone-search!
                        sess (as-fixnum-or (hash-get-default pl "slot_id") 0)
                        (as-fixnum-or (hash-get-default pl "unified_floor") 0)
                        rounds: nr beam-width: bw max-repulsions: mrep steer-layer: slay
                        repulsion-alpha: alpha gamma: gamma rep-penalty: rpen
                        exclude-toks: excl warm-row-idx: wrow allow-warm-entry?: awarm?
                        lazy-checkpoint?: lazy? prewarm-compaction?: prew?))))
        (let* ((ok? (and (fx= rc 0) (not rb?) (fx= r-exec nr) (fx= r-cert nr)
                         (fx= fwd-s 0) (fx= rep-s 0) (fx= bloat 0)
                         (or (not warm?) (fx= tot-s 0))
                         (fx<= rep-u +mcone-autonomous-max-repulsions+)
                         (fx= fp (fx+ sp tcomm)) (fx= (length digs) nr)))
               (ser-eq (fx* nr bw))
               (gain   (fl/ (fl* (exact->inexact (fxmax 1 ser-eq)) t-unit) (flmax 0.001 tot-ms))))
          (when ok? (record-probe!))
          (hash-put-alist! meta `(("admitted" . ,ok?) ("zero_seed_multi_root" . #t)
                                  ("warm_entry" . ,warm?) ("lazy_checkpoint" . ,lazy?)
                                  ("prewarm_compaction" . ,prew?)
                                  ("total_seed_waves" . ,tot-s) ("forwarded_seed_waves" . ,fwd-s)
                                  ("repulsion_seed_waves" . ,rep-s) ("requested_rounds" . ,nr)
                                  ("rounds_executed" . ,r-exec) ("certified_rounds" . ,r-cert)
                                  ("beam_width" . ,bw) ("rolled_back" . ,rb?)
                                  ("start_pos" . ,sp) ("final_pos" . ,fp)
                                  ("total_committed_tokens" . ,tcomm) ("committed_tokens" . ,ctoks)
                                  ("last_next_token" . ,ltok) ("repulsions_used" . ,rep-u)
                                  ("added_prompt_tokens" . ,bloat) ("digest_chain" . ,digs)
                                  ("round_telemetry" . ,tel) ("total_ms" . ,tot-ms)
                                  ("effective_speedup" . ,gain)
                                  ("lockstep_monotonic" . ,(fx= fp (fx+ sp tcomm)))))
          (values #t (if ok? (number->string ltok) "")
                  (if ok? "mcone_zero_seed_search_ok"
                    (if rb? "mcone_zero_seed_search_rolled_back" "mcone_zero_seed_search_failed"))
                  r-exec 0 (if ok? (fx* tcomm 16384) 0) meta))))
     (else
      (hash-put-alist! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_speculative_multi_root"` (POO policy-driven depth-2 multi-root
;; speculative tree expansion with lossless `n_acc in {1, 2}` dual-commit,
;; zero-blit lazy checkpointing, compaction PSO pre-warm & Lean 4 digests).
(def (handle-http-mcone-speculative-multi-root! pl meta sess mcone-spec-fn record-probe!)
  (let* ((nr     (as-fixnum-or  (hash-get-default pl "rounds") 2))
         (rw     (as-fixnum-or  (hash-get-default pl "root_width") 4))
         (mrep   (as-fixnum-or  (hash-get-default pl "max_repulsions") 2))
         (slay   (as-fixnum-or  (hash-get-default pl "steer_layer") 16))
         (alpha  (as-flonum-or  (hash-get-default pl "repulsion_alpha") 1.5))
         (gamma  (as-flonum-or  (hash-get-default pl "gamma") 0.5))
         (rpen   (as-flonum-or  (hash-get-default pl "rep_penalty") 1.5))
         (wrow   (as-fixnum-or  (hash-get-default pl "warm_row_idx") 0))
         (awarm? (not (eq? (hash-get-default pl "allow_warm_entry") #f)))
         (lazy?  (not (eq? (hash-get-default pl "lazy_checkpoint") #f)))
         (prew?  (not (eq? (hash-get-default pl "prewarm_compaction") #f)))
         (adapt? (not (eq? (hash-get-default pl "adaptive_tree") #f)))
         (fast?  (not (eq? (hash-get-default pl "use_fast_topk") #f)))
         (cont?  (eq? (hash-get-default pl "stream_continue") #t))
         (rst?   (eq? (hash-get-default pl "reset_stream") #t))
         (ucal?  (not (eq? (hash-get-default pl "use_calibrator") #f)))
         (df-pth (let ((p (hash-get-default pl "dflash_path")))
                   (if (and (string? p) (fx> (string-length p) 0)) p "")))
         (ns-req (or (eq? (hash-get-default pl "use_neural_spine") #t)
                     (fx> (string-length df-pth) 0)))
         (df-blk (as-fixnum-or  (hash-get-default pl "dflash_block_size") 8))
         (rcmp?  (not (eq? (hash-get-default pl "adaptive_root_compress") #f)))
         (sid    (let ((s (hash-get-default pl "session_id")))
                   (if (and (string? s) (fx> (string-length s) 0)) s "default")))
         (max-d  (as-fixnum-or  (hash-get-default pl "max_spec_depth")
                                (if ns-req 7 (if adapt? 4 2))))
         (seeds  (let ((s (hash-get-default pl "seed_tokens"))) (if (list? s) s '())))
         (excl   (let ((e (hash-get-default pl "exclude_tokens"))) (if (list? e) e '())))
         (t-unit (as-flonum-or  (hash-get-default pl "unit_wave_ms") 20.17)))
    (cond
     ((or (fx< nr 1) (fx< rw 2) (fx> rw 8))
      (hash-put-alist! meta `(("admitted" . #f) ("rounds" . ,nr) ("root_width" . ,rw)
                              ("reason" . "invalid_speculative_multi_root_params")))
      (values #t "" "invalid_speculative_multi_root_params" 0 0 0 meta))
     ((or (procedure? mcone-spec-fn) (mtl-graph-session-vector? sess))
      (let* ((base-p (cond (ns-req MconeNeuralSpinePolicy.)
                           (cont?  MconeStreamPolicy.)
                           (adapt? MconeAdaptiveTreePolicy.)
                           (else   MconeSpeculativeDepth2Policy.)))
             (policy (.cc base-p
                          rounds: nr root-width: rw max-repulsions: mrep steer-layer: slay
                          repulsion-alpha: alpha gamma: gamma rep-penalty: rpen
                          warm-row-idx: wrow allow-warm-entry?: awarm?
                          lazy-checkpoint?: lazy? prewarm-compaction?: prew?
                          adaptive-tree?: adapt? use-fast-topk?: fast?
                          neural-spine?: ns-req max-spec-depth: max-d
                          adaptive-root-compress?: rcmp?
                          dflash-block-size: df-blk))
             (s-slot (as-fixnum-or (hash-get-default pl "slot_id") 0))
             (ufloor (as-fixnum-or (hash-get-default pl "unified_floor") 0)))
        (let-values (((out contig? eblit cal-ewma cal-reg st-turns nsh)
                      (cond
                       ((procedure? mcone-spec-fn)
                        (values (mcone-spec-fn policy) #f 0 -1 "disabled" 0 #f))
                       (cont?
                        (let* ((st    (%get-or-create-http-stream! sid rst? '()))
                               (cur-h (mcone-stream-state-neural-spine st))
                               (h-use (cond
                                       ((not (and ns-req (mtl-graph-session-vector? sess) (fx> (string-length df-pth) 0)))
                                        #f)
                                       ((and (not rst?) (mcone-neural-spine-handle? cur-h)
                                             (equal? (mcone-neural-spine-handle-dflash-path cur-h) df-pth)
                                             (equal? (mcone-neural-spine-handle-owner-id cur-h) sid))
                                        cur-h)
                                       (else
                                        (mcone-neural-spine-attach-dflash! sess df-pth policy: policy owner-id: sid)))))
                          (when (mcone-neural-spine-handle? h-use)
                            (mcone-stream-attach-neural-spine! st h-use))
                          (let-values (((o cg eb)
                                        (mcone-stream-run-turn!
                                          st sess fallback-slot-id: s-slot unified-floor: ufloor
                                          policy: policy seed-tokens: seeds exclude-toks: excl
                                          use-calibrator?: ucal?)))
                            (let ((cal (mcone-stream-state-calibrator st)))
                              (values o cg eb
                                      (mcone-calibrator-state-ewma-bps cal)
                                      (symbol->string (mcone-calibrator-regime cal))
                                      (mcone-stream-state-turns-executed st)
                                      h-use)))))
                       (else
                        (let* ((h-use (and ns-req (mtl-graph-session-vector? sess) (fx> (string-length df-pth) 0)
                                           (mcone-neural-spine-attach-dflash! sess df-pth policy: policy owner-id: sid)))
                               (cal   (and ucal? (new-mcone-calibrator-state)))
                               (sfn   (and (mcone-neural-spine-handle? h-use)
                                           (mcone-neural-spine-propose-fn h-use calibrator: cal policy: policy)))
                               (cfn   (and (mcone-neural-spine-handle? h-use)
                                           (mcone-neural-spine-commit-fn h-use)))
                               (yfn   (and (mcone-neural-spine-handle? h-use)
                                           (mcone-neural-spine-sync-fn h-use)))
                               (o     (mcone-run-speculative-multi-root-search!
                                        sess s-slot ufloor
                                        policy: policy exclude-toks: excl seed-tokens: seeds
                                        calibrator: cal spine-draft-fn: sfn on-commit-fn: cfn on-sync-fn: yfn)))
                          (values o #f (if (fx>= s-slot 0) 1 0)
                                  (if cal (mcone-calibrator-state-ewma-bps cal) -1)
                                  (if cal (symbol->string (mcone-calibrator-regime cal)) "disabled")
                                  1 h-use))))))
          (let* ((rc     (mcone-spec-search-outcome-rc out))
                 (r-exec (mcone-spec-search-outcome-rounds-executed out))
                 (r-cert (mcone-spec-search-outcome-certified-rounds out))
                 (warm?  (mcone-spec-search-outcome-warm-entry? out))
                 (lcp?   (mcone-spec-search-outcome-lazy-checkpoint? out))
                 (pw-cnt (mcone-spec-search-outcome-prewarmed-pso-count out))
                 (hblits (mcone-spec-search-outcome-healthy-inter-blits out))
                 (tot-s  (mcone-spec-search-outcome-total-seed-waves out))
                 (fwd-s  (mcone-spec-search-outcome-forwarded-seed-waves out))
                 (shits  (mcone-spec-search-outcome-spec-hits out))
                 (smiss  (mcone-spec-search-outcome-spec-misses out))
                 (sp     (mcone-spec-search-outcome-start-pos out))
                 (fp     (mcone-spec-search-outcome-final-pos out))
                 (tcomm  (mcone-spec-search-outcome-total-committed-tokens out))
                 (ctoks  (mcone-spec-search-outcome-committed-tokens out))
                 (ltok   (mcone-spec-search-outcome-last-next-token out))
                 (rep-u  (mcone-spec-search-outcome-repulsions-used out))
                 (bloat  (mcone-spec-search-outcome-added-prompt-tokens out))
                 (rb?    (mcone-spec-search-outcome-rolled-back? out))
                 (digs   (mcone-spec-search-outcome-digest-chain out))
                 (tel    (mcone-spec-search-outcome-round-telemetry out))
                 (tot-ms (mcone-spec-search-outcome-total-ms out))
                 (ok?    (and (fx= rc 0) (not rb?) (fx= r-exec nr) (fx= r-cert nr)
                              (fx= fwd-s 0) (fx= bloat 0)
                              (or (not warm?) (fx= tot-s 0))
                              (or (not lcp?) (fx= hblits 0))
                              (fx>= tcomm (fx+ nr shits))
                              (fx<= rep-u +mcone-autonomous-max-repulsions+)
                              (fx= fp (fx+ sp tcomm)) (fx= (length digs) nr)))
                 (ser-eq (fx* nr (fx* 2 rw)))
                 (gain   (fl/ (fl* (exact->inexact (fxmax 1 ser-eq)) t-unit) (flmax 0.001 tot-ms))))
            (when ok? (record-probe!))
            (hash-put-alist! meta `(("admitted" . ,ok?) ("speculative_multi_root" . #t)
                                    ("stream_continue" . ,cont?) ("contiguous_turn" . ,contig?)
                                    ("entry_restore_blits" . ,eblit) ("stream_turns" . ,st-turns)
                                    ("neural_spine_active" . ,(mcone-neural-spine-handle? nsh))
                                    ("neural_spine_proposals" . ,(if (mcone-neural-spine-handle? nsh) (mcone-neural-spine-handle-proposals nsh) 0))
                                    ("neural_spine_prefetch_hits" . ,(if (mcone-neural-spine-handle? nsh) (mcone-neural-spine-handle-prefetch-hits nsh) 0))
                                    ("neural_spine_fork_proposals" . ,(if (mcone-neural-spine-handle? nsh) (mcone-neural-spine-handle-fork-proposals nsh) 0))
                                    ("neural_spine_resyncs" . ,(if (mcone-neural-spine-handle? nsh) (mcone-neural-spine-handle-resyncs nsh) 0))
                                    ("neural_spine_max_depth" . ,(if (mcone-neural-spine-handle? nsh) (mcone-neural-spine-handle-max-depth-proposed nsh) 0))
                                    ("neural_spine_draft_ms" . ,(if (mcone-neural-spine-handle? nsh) (mcone-neural-spine-handle-draft-ms-total nsh) 0.0))
                                    ("calibrator_ewma_bps" . ,cal-ewma) ("calibrator_regime" . ,cal-reg)
                                    ("warm_entry" . ,warm?) ("lazy_checkpoint" . ,lcp?)
                                    ("prewarm_compaction" . ,prew?) ("prewarmed_pso_count" . ,pw-cnt)
                                    ("healthy_inter_blits" . ,hblits) ("total_seed_waves" . ,tot-s)
                                    ("forwarded_seed_waves" . ,fwd-s) ("spec_hits" . ,shits)
                                    ("spec_misses" . ,smiss) ("requested_rounds" . ,nr)
                                    ("rounds_executed" . ,r-exec) ("certified_rounds" . ,r-cert)
                                    ("root_width" . ,rw) ("rolled_back" . ,rb?)
                                    ("start_pos" . ,sp) ("final_pos" . ,fp)
                                    ("total_committed_tokens" . ,tcomm) ("committed_tokens" . ,ctoks)
                                    ("last_next_token" . ,ltok) ("repulsions_used" . ,rep-u)
                                    ("added_prompt_tokens" . ,bloat) ("digest_chain" . ,digs)
                                    ("round_telemetry" . ,tel) ("total_ms" . ,tot-ms)
                                    ("effective_speedup" . ,gain)
                                    ("lockstep_monotonic" . ,(fx= fp (fx+ sp tcomm)))))
            (values #t (if ok? (number->string ltok) "")
                    (if ok? "mcone_speculative_multi_root_ok"
                      (if rb? "mcone_speculative_multi_root_rolled_back" "mcone_speculative_multi_root_failed"))
                    r-exec 0 (if ok? (fx* tcomm 16384) 0) meta)))))
     (else
      (hash-put-alist! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))
