;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/mcone-serving/mcone-actions
;;; Feature:   `(http-plane +mcone-serving)` — Tree-Masked `M-Cone` Probing,
;;;            Direct Promotion, Chunked Forest, Beam Rollout & Autonomous Search
;;;            via `prefix-in` on `Models.MtlGraph` (`< 290 LOC`, zero bypass imports).

(import (prefix-in :tao3k/kontinuum/runtime/edvm/whitebox-leverage-compiler edvm.)
        (prefix-in :tao3k/kontinuum/models/mtl-graph/interface mg.)
        (prefix-in :tao3k/kontinuum/models/mtl-graph/features/mcone/interface mcone.)
        "./func.ss"
        "./mcone-search.ss")

(export
  handle-http-mcone-tree-probe!
  handle-http-mcone-tree-promote!
  handle-http-mcone-forest-probe!
  handle-http-mcone-forest-promote!
  handle-http-mcone-beam-rollout!
  handle-http-mcone-autonomous-search!
  handle-http-mcone-zero-seed-search!
  handle-http-mcone-speculative-multi-root!
  reset-http-mcone-streams!)

(declare (block) (standard-bindings) (extended-bindings))

;; Action: `"mcone_tree_probe"`
(def (handle-http-mcone-tree-probe! pl meta sess-in mcone-tree-fn record-probe!)
  (let* ((sess   (mg.unwrap-mtl-graph-session sess-in))
         (blists (let ((b (mcone-srv-ref pl "branch_token_lists"))) (if (list? b) b '())))
         (nb     (length blists))
         (t-unit (mcone-srv-flo (mcone-srv-ref pl "unit_wave_ms") 19.11)))
    (cond
     ((fx< nb 2)
      (mcone-srv-put*! meta `(("admitted" . #f) ("branch_count" . ,nb) ("reason" . "invalid_mcone_tree_branches")))
      (values #t "" "invalid_mcone_tree_branches" 0 0 0 meta))
     ((or (procedure? mcone-tree-fn) (mg.mtl-graph-session-admitted? sess-in))
      (let-values (((rc tot ro-m xb b-idx ptoks tvals bi wms pre-p post-p)
                    (if (procedure? mcone-tree-fn)
                      (mcone-tree-fn blists)
                      (mcone.mtl-graph-session-eval-mcone-tree!
                        sess (mcone-srv-fx (mcone-srv-ref pl "slot_id") 0)
                        (mcone-srv-fx (mcone-srv-ref pl "unified_floor") 0) blists))))
        (let-values (((dom? gain)
                      (edvm.edvm-plan-single-wave-batch-leverage tot t-unit (flmax 0.001 wms))))
          (let ((ok? (and (fx= rc 0) (fx= xb 0) (fx= pre-p post-p))))
            (when ok? (record-probe!))
            (mcone-srv-put*! meta `(("admitted" . ,ok?) ("tree_masked" . #t)
                                    ("node_count" . ,tot) ("branch_count" . ,nb)
                                    ("gdn_ro_mode" . ,ro-m) ("sibling_cross_bits" . ,xb)
                                    ("gpu_wakes" . 1) ("wave_ms" . ,wms)
                                    ("single_wave_dominates" . ,dom?) ("effective_speedup" . ,gain)
                                    ("best_branch_index" . ,bi) ("branch_node_indices" . ,b-idx)
                                    ("predicted_tokens" . ,ptoks) ("top_logits" . ,tvals)
                                    ("pre_probe_pos" . ,pre-p) ("post_probe_pos" . ,post-p)
                                    ("lineage_conserved" . ,(fx= pre-p post-p))))
            (values #t
                    (if (and ok? (fx>= bi 0) (fx< bi (length b-idx)))
                      (number->string (list-ref ptoks (car (reverse (list-ref b-idx bi)))))
                      "")
                    (if ok? "mcone_tree_single_wave_ok" "mcone_tree_probe_failed")
                    1 0 (if ok? (fx* (fx- tot 1) 16384) 0) meta)))))
     (else
      (mcone-srv-put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_tree_promote"`
(def (handle-http-mcone-tree-promote! pl meta sess-in mcone-promote-fn record-probe!)
  (let* ((sess   (mg.unwrap-mtl-graph-session sess-in))
         (blists (let ((b (mcone-srv-ref pl "branch_token_lists"))) (if (list? b) b '())))
         (nb     (length blists))
         (sel-b  (mcone-srv-ref pl "select_branch_index"))
         (sel-fn (and (fixnum? sel-b) (lambda (_bi _pt _tv) sel-b)))
         (t-unit (mcone-srv-flo (mcone-srv-ref pl "unit_wave_ms") 19.11)))
    (cond
     ((fx< nb 2)
      (mcone-srv-put*! meta `(("admitted" . #f) ("branch_count" . ,nb) ("reason" . "invalid_mcone_tree_branches")))
      (values #t "" "invalid_mcone_tree_branches" 0 0 0 meta))
     ((and (fixnum? sel-b) (or (fx< sel-b 0) (fx>= sel-b nb)))
      (mcone-srv-put*! meta `(("admitted" . #f) ("select_branch_index" . ,sel-b) ("branch_count" . ,nb)
                              ("reason" . "invalid_select_branch_index")))
      (values #t "" "invalid_select_branch_index" 0 0 0 meta))
     ((or (procedure? mcone-promote-fn) (mg.mtl-graph-session-admitted? sess-in))
      (let-values (((rc tot ro-m xb sel-out clen ncmp? next-tok b-idx ptoks tvals wms cms pre-p post-p)
                    (if (procedure? mcone-promote-fn)
                      (mcone-promote-fn blists sel-b)
                      (mcone.mtl-graph-session-eval-and-promote-mcone-tree!
                        sess (mcone-srv-fx (mcone-srv-ref pl "slot_id") 0)
                        (mcone-srv-fx (mcone-srv-ref pl "unified_floor") 0) blists
                        branch-selector-fn: sel-fn))))
        (let-values (((dom? gain)
                      (edvm.edvm-plan-single-wave-batch-leverage tot t-unit (flmax 0.001 (fl+ wms cms)))))
          (let ((ok? (and (fx= rc 0) (fx= xb 0) (fx> clen 0) (fx= post-p (fx+ pre-p clen)))))
            (when ok? (record-probe!))
            (mcone-srv-put*! meta `(("admitted" . ,ok?) ("tree_masked" . #t) ("promoted" . ,ok?)
                                    ("node_count" . ,tot) ("branch_count" . ,nb)
                                    ("gdn_ro_mode" . ,ro-m) ("sibling_cross_bits" . ,xb)
                                    ("winning_branch_index" . ,sel-out) ("committed_len" . ,clen)
                                    ("needs_compact" . ,ncmp?) ("next_token" . ,next-tok)
                                    ("gpu_wakes" . 1) ("wave_ms" . ,wms) ("commit_cb_ms" . ,cms)
                                    ("single_wave_dominates" . ,dom?) ("effective_speedup" . ,gain)
                                    ("branch_node_indices" . ,b-idx) ("predicted_tokens" . ,ptoks)
                                    ("top_logits" . ,tvals) ("pre_promote_pos" . ,pre-p)
                                    ("post_promote_pos" . ,post-p)
                                    ("lockstep_advanced" . ,(fx= post-p (fx+ pre-p clen)))))
            (values #t (if ok? (number->string next-tok) "")
                    (if ok? "mcone_tree_promoted_ok" "mcone_tree_promote_failed")
                    1 0 (if ok? (fx* tot 16384) 0) meta)))))
     (else
      (mcone-srv-put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_forest_probe"`
(def (handle-http-mcone-forest-probe! pl meta sess-in mcone-forest-fn record-probe!)
  (let* ((sess   (mg.unwrap-mtl-graph-session sess-in))
         (blists (let ((b (mcone-srv-ref pl "branch_token_lists"))) (if (list? b) b '())))
         (nb     (length blists))
         (t-unit (mcone-srv-flo (mcone-srv-ref pl "unit_wave_ms") 19.11)))
    (cond
     ((fx< nb 2)
      (mcone-srv-put*! meta `(("admitted" . #f) ("branch_count" . ,nb) ("reason" . "invalid_mcone_forest_branches")))
      (values #t "" "invalid_mcone_forest_branches" 0 0 0 meta))
     ((or (procedure? mcone-forest-fn) (mg.mtl-graph-session-admitted? sess-in))
      (let-values (((rc n-ch max-cn min-ro tot-xb bres best-b tot-ms pre-p post-p)
                    (if (procedure? mcone-forest-fn)
                      (mcone-forest-fn blists)
                      (mcone.mtl-graph-session-eval-mcone-forest!
                        sess (mcone-srv-fx (mcone-srv-ref pl "slot_id") 0)
                        (mcone-srv-fx (mcone-srv-ref pl "unified_floor") 0) blists))))
        (let* ((tot-br-nodes (mcone-srv-sum-branch-nodes blists))
               (ok? (and (fx= rc 0) (fx= tot-xb 0) (fx= (length bres) nb) (fx= pre-p post-p)))
               (gain (fl/ (fl* (exact->inexact (fxmax 1 (fx+ nb tot-br-nodes))) t-unit) (flmax 0.001 tot-ms))))
          (when ok? (record-probe!))
          (mcone-srv-put*! meta `(("admitted" . ,ok?) ("chunked_forest" . #t)
                                  ("branch_count" . ,nb) ("covered_branches" . ,(length bres))
                                  ("chunk_count" . ,n-ch) ("max_chunk_nodes" . ,max-cn)
                                  ("min_gdn_ro_mode" . ,min-ro) ("total_cross_bits" . ,tot-xb)
                                  ("gpu_wakes" . ,n-ch) ("total_wave_ms" . ,tot-ms)
                                  ("effective_speedup" . ,gain) ("best_branch_index" . ,best-b)
                                  ("branch_leaf_tokens" . ,(map cadr bres))
                                  ("branch_leaf_logits" . ,(map caddr bres))
                                  ("pre_probe_pos" . ,pre-p) ("post_probe_pos" . ,post-p)
                                  ("lineage_conserved" . ,(fx= pre-p post-p))))
          (values #t
                  (if (and ok? (fx>= best-b 0) (fx< best-b (length bres)))
                    (number->string (cadr (list-ref bres best-b)))
                    "")
                  (if ok? "mcone_forest_chunked_ok" "mcone_forest_probe_failed")
                  n-ch 0 (if ok? (fx* tot-br-nodes 16384) 0) meta))))
     (else
      (mcone-srv-put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_forest_promote"`
(def (handle-http-mcone-forest-promote! pl meta sess-in mcone-forest-promote-fn record-probe!)
  (let* ((sess   (mg.unwrap-mtl-graph-session sess-in))
         (blists (let ((b (mcone-srv-ref pl "branch_token_lists"))) (if (list? b) b '())))
         (nb     (length blists))
         (sel-b  (mcone-srv-ref pl "select_branch_index"))
         (sel-fn (and (fixnum? sel-b) (lambda (_ord) sel-b)))
         (t-unit (mcone-srv-flo (mcone-srv-ref pl "unit_wave_ms") 19.11)))
    (cond
     ((fx< nb 2)
      (mcone-srv-put*! meta `(("admitted" . #f) ("branch_count" . ,nb) ("reason" . "invalid_mcone_forest_branches")))
      (values #t "" "invalid_mcone_forest_branches" 0 0 0 meta))
     ((and (fixnum? sel-b) (or (fx< sel-b 0) (fx>= sel-b nb)))
      (mcone-srv-put*! meta `(("admitted" . #f) ("select_branch_index" . ,sel-b) ("branch_count" . ,nb)
                              ("reason" . "invalid_select_branch_index")))
      (values #t "" "invalid_select_branch_index" 0 0 0 meta))
     ((or (procedure? mcone-forest-promote-fn) (mg.mtl-graph-session-admitted? sess-in))
      (let-values (((rc n-ch max-cn min-ro tot-xb sb sch fp? ex-fw clen ntok bres ems pms pre-p post-p cm dig)
                    (if (procedure? mcone-forest-promote-fn)
                      (mcone-forest-promote-fn blists sel-b)
                      (mcone.mtl-graph-session-eval-and-promote-mcone-forest!
                        sess (mcone-srv-fx (mcone-srv-ref pl "slot_id") 0)
                        (mcone-srv-fx (mcone-srv-ref pl "unified_floor") 0) blists
                        branch-selector-fn: sel-fn))))
        (let* ((tot-br-nodes (mcone-srv-sum-branch-nodes blists))
               (ok? (and (fx= rc 0) (fx= tot-xb 0) (fx= cm mcone.+mcone-promotion-full-cert-mask+)
                         (fx> clen 0) (fx= post-p (fx+ pre-p clen))))
               (tot-ms (fl+ ems pms))
               (gain (fl/ (fl* (exact->inexact (fxmax 1 (fx+ nb tot-br-nodes))) t-unit) (flmax 0.001 tot-ms))))
          (when ok? (record-probe!))
          (mcone-srv-put*! meta `(("admitted" . ,ok?) ("chunked_forest" . #t) ("promoted" . ,ok?)
                                  ("branch_count" . ,nb) ("chunk_count" . ,n-ch)
                                  ("max_chunk_nodes" . ,max-cn) ("min_gdn_ro_mode" . ,min-ro)
                                  ("total_cross_bits" . ,tot-xb)
                                  ("selected_branch_index" . ,sb) ("selected_chunk_index" . ,sch)
                                  ("fast_path" . ,fp?) ("extra_forward_waves" . ,ex-fw)
                                  ("committed_len" . ,clen) ("next_token" . ,ntok)
                                  ("gpu_wakes" . ,(fx+ n-ch ex-fw))
                                  ("eval_ms" . ,ems) ("promote_ms" . ,pms)
                                  ("effective_speedup" . ,gain)
                                  ("branch_leaf_tokens" . ,(map cadr bres))
                                  ("branch_leaf_logits" . ,(map caddr bres))
                                  ("pre_promote_pos" . ,pre-p) ("post_promote_pos" . ,post-p)
                                  ("lockstep_advanced" . ,(fx= post-p (fx+ pre-p clen)))
                                  ("cert_mask" . ,cm) ("proof_digest" . ,dig)))
          (values #t (if ok? (number->string ntok) "")
                  (if ok? "mcone_forest_promoted_ok" "mcone_forest_promote_failed")
                  (fx+ n-ch ex-fw) 0 (if ok? (fx* tot-br-nodes 16384) 0) meta))))
     (else
      (mcone-srv-put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_beam_rollout"`
(def (handle-http-mcone-beam-rollout! pl meta sess-in mcone-beam-rollout-fn record-probe!)
  (let* ((sess   (mg.unwrap-mtl-graph-session sess-in))
         (raw-rs (let ((r (mcone-srv-ref pl "rounds"))) (if (list? r) r '())))
         (specs  (mcone-srv-parse-round-specs raw-rs))
         (nr     (length specs))
         (t-unit (mcone-srv-flo (mcone-srv-ref pl "unit_wave_ms") 19.11)))
    (cond
     ((fx< nr 1)
      (mcone-srv-put*! meta `(("admitted" . #f) ("round_count" . ,nr) ("reason" . "invalid_beam_rollout_rounds")))
      (values #t "" "invalid_beam_rollout_rounds" 0 0 0 meta))
     ((or (procedure? mcone-beam-rollout-fn) (mg.mtl-graph-session-admitted? sess-in))
      (let-values (((rc r-exec r-cert sp fp tot-comm last-tok rb? digs tel tot-ms)
                    (if (procedure? mcone-beam-rollout-fn)
                      (mcone-beam-rollout-fn specs)
                      (mcone.mtl-graph-session-run-mcone-beam-rollout!
                        sess (mcone-srv-fx (mcone-srv-ref pl "slot_id") 0)
                        (mcone-srv-fx (mcone-srv-ref pl "unified_floor") 0) specs))))
        (let* ((ok? (and (fx= rc 0) (not rb?) (fx= r-exec nr) (fx= r-cert nr)
                         (fx= fp (fx+ sp tot-comm)) (fx= (length digs) nr)))
               (tot-nodes (let lp ((xs specs) (a 0))
                            (if (null? xs) a
                              (let ((bl (caar xs)))
                                (lp (cdr xs) (fx+ a (length bl) (mcone-srv-sum-branch-nodes bl)))))))
               (gain (fl/ (fl* (exact->inexact (fxmax 1 tot-nodes)) t-unit) (flmax 0.001 tot-ms))))
          (when ok? (record-probe!))
          (mcone-srv-put*! meta `(("admitted" . ,ok?) ("beam_rollout" . #t)
                                  ("requested_rounds" . ,nr) ("rounds_executed" . ,r-exec)
                                  ("certified_rounds" . ,r-cert) ("rolled_back" . ,rb?)
                                  ("start_pos" . ,sp) ("final_pos" . ,fp)
                                  ("total_committed_tokens" . ,tot-comm) ("last_next_token" . ,last-tok)
                                  ("digest_chain" . ,digs) ("round_telemetry" . ,tel)
                                  ("total_ms" . ,tot-ms) ("effective_speedup" . ,gain)
                                  ("lockstep_monotonic" . ,(fx= fp (fx+ sp tot-comm)))))
          (values #t (if ok? (number->string last-tok) "")
                  (if ok? "mcone_beam_rollout_ok"
                    (if rb? "mcone_beam_rollout_rolled_back" "mcone_beam_rollout_failed"))
                  r-exec 0 (if ok? (fx* tot-comm 16384) 0) meta))))
     (else
      (mcone-srv-put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_autonomous_search"`
(def (handle-http-mcone-autonomous-search! pl meta sess-in mcone-auto-fn record-probe!)
  (let* ((sess   (mg.unwrap-mtl-graph-session sess-in))
         (nr     (mcone-srv-fx  (mcone-srv-ref pl "rounds") 2))
         (bw     (mcone-srv-fx  (mcone-srv-ref pl "beam_width") 6))
         (depth  (mcone-srv-fx  (mcone-srv-ref pl "lookahead_depth") 1))
         (mrep   (mcone-srv-fx  (mcone-srv-ref pl "max_repulsions") 2))
         (slay   (mcone-srv-fx  (mcone-srv-ref pl "steer_layer") 16))
         (alpha  (mcone-srv-flo (mcone-srv-ref pl "repulsion_alpha") 1.5))
         (gamma  (mcone-srv-flo (mcone-srv-ref pl "gamma") 0.5))
         (rpen   (mcone-srv-flo (mcone-srv-ref pl "rep_penalty") 1.5))
         (excl   (let ((e (mcone-srv-ref pl "exclude_tokens"))) (if (list? e) e '())))
         (t-unit (mcone-srv-flo (mcone-srv-ref pl "unit_wave_ms") 19.11)))
    (cond
     ((or (fx< nr 1) (fx< bw 2) (fx> bw 12) (not (or (fx= depth 1) (fx= depth 2))))
      (mcone-srv-put*! meta `(("admitted" . #f) ("rounds" . ,nr) ("beam_width" . ,bw)
                              ("lookahead_depth" . ,depth) ("reason" . "invalid_autonomous_search_params")))
      (values #t "" "invalid_autonomous_search_params" 0 0 0 meta))
     ((or (procedure? mcone-auto-fn) (mg.mtl-graph-session-admitted? sess-in))
      (let-values (((rc r-exec r-cert sp fp tcomm ctoks ltok rep-u bloat rb? digs tel tot-ms)
                    (if (procedure? mcone-auto-fn)
                      (mcone-auto-fn nr bw depth mrep alpha)
                      (mcone.mtl-graph-session-autonomous-mcone-search!
                        sess (mcone-srv-fx (mcone-srv-ref pl "slot_id") 0)
                        (mcone-srv-fx (mcone-srv-ref pl "unified_floor") 0)
                        rounds: nr beam-width: bw lookahead-depth: depth
                        max-repulsions: mrep steer-layer: slay repulsion-alpha: alpha
                        gamma: gamma rep-penalty: rpen exclude-toks: excl))))
        (let* ((ok? (and (fx= rc 0) (not rb?) (fx= r-exec nr) (fx= r-cert nr)
                         (fx= bloat 0) (fx<= rep-u mcone.+mcone-autonomous-max-repulsions+)
                         (fx= fp (fx+ sp tcomm)) (fx= (length digs) nr)))
               (ser-eq (fx* nr (fx* bw (fx+ depth 1))))
               (gain   (fl/ (fl* (exact->inexact (fxmax 1 ser-eq)) t-unit) (flmax 0.001 tot-ms))))
          (when ok? (record-probe!))
          (mcone-srv-put*! meta `(("admitted" . ,ok?) ("autonomous_search" . #t)
                                  ("requested_rounds" . ,nr) ("rounds_executed" . ,r-exec)
                                  ("certified_rounds" . ,r-cert) ("beam_width" . ,bw)
                                  ("lookahead_depth" . ,depth) ("rolled_back" . ,rb?)
                                  ("start_pos" . ,sp) ("final_pos" . ,fp)
                                  ("total_committed_tokens" . ,tcomm)
                                  ("committed_tokens" . ,ctoks) ("last_next_token" . ,ltok)
                                  ("repulsions_used" . ,rep-u) ("added_prompt_tokens" . ,bloat)
                                  ("digest_chain" . ,digs) ("round_telemetry" . ,tel)
                                  ("total_ms" . ,tot-ms) ("effective_speedup" . ,gain)
                                  ("lockstep_monotonic" . ,(fx= fp (fx+ sp tcomm)))))
          (values #t (if ok? (number->string ltok) "")
                  (if ok? "mcone_autonomous_search_ok"
                    (if rb? "mcone_autonomous_search_rolled_back" "mcone_autonomous_search_failed"))
                  r-exec 0 (if ok? (fx* tcomm 16384) 0) meta))))
     (else
      (mcone-srv-put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))
