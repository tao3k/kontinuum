;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/whitebox-thinking-mcone
;;; Plane:     Server.HttpPlane (Pure-Scheme Online HTTP Action Handlers for
;;;            Tree-Masked `M-Cone` Probing, Single-CB Direct Promotion, Chunked
;;;            Forest Probing/Promotion, and Multi-Round Certified Beam Rollout;
;;;            `< 320 LOC`, zero C/FFI).

(import :tao3k/kontinuum/runtime/edvm/whitebox-leverage-compiler
        :tao3k/kontinuum/models/mtl-graph/session-lineage
        :tao3k/kontinuum/models/mtl-graph/whitebox-repulsion-session
        :tao3k/kontinuum/models/mtl-graph/mcone-tree-promotion
        :tao3k/kontinuum/models/mtl-graph/mcone-beam-rollout
        :tao3k/kontinuum/models/mtl-graph/mcone-autonomous-search
        :tao3k/kontinuum/models/mtl-graph/mcone-zero-seed-frontier)

(export
  handle-http-mcone-tree-probe!
  handle-http-mcone-tree-promote!
  handle-http-mcone-forest-probe!
  handle-http-mcone-forest-promote!
  handle-http-mcone-beam-rollout!
  handle-http-mcone-autonomous-search!
  handle-http-mcone-zero-seed-search!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%hg tbl (k : :string) (default #f))
  (if (hash-table? tbl) (hash-ref tbl k default) default))

(def (%put*! ht kvs)
  (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv))) kvs))

(def (%fx  v (fb : :fixnum)) => :fixnum (if (fixnum? v) v fb))
(def (%flo v (fb : :flonum)) => :flonum (if (real? v) (exact->inexact v) fb))

;; Action: `"mcone_tree_probe"` (read-only single-wave `is_tree = 1` tree probe).
(def (handle-http-mcone-tree-probe! pl meta sess mcone-tree-fn record-probe!)
  (let* ((blists (let ((b (%hg pl "branch_token_lists"))) (if (list? b) b '())))
         (nb     (length blists))
         (t-unit (%flo (%hg pl "unit_wave_ms") 19.11)))
    (cond
     ((fx< nb 2)
      (%put*! meta `(("admitted" . #f) ("branch_count" . ,nb) ("reason" . "invalid_mcone_tree_branches")))
      (values #t "" "invalid_mcone_tree_branches" 0 0 0 meta))
     ((or (procedure? mcone-tree-fn) (mtl-graph-session-vector? sess))
      (let-values (((rc tot ro-m xb b-idx ptoks tvals bi wms pre-p post-p)
                    (if (procedure? mcone-tree-fn)
                      (mcone-tree-fn blists)
                      (mtl-graph-session-eval-mcone-tree!
                        sess (%fx (%hg pl "slot_id") 0)
                        (%fx (%hg pl "unified_floor") 0) blists))))
        (let-values (((dom? gain)
                      (edvm-plan-single-wave-batch-leverage tot t-unit (flmax 0.001 wms))))
          (let ((ok? (and (fx= rc 0) (fx= xb 0) (fx= pre-p post-p))))
            (when ok? (record-probe!))
            (%put*! meta `(("admitted" . ,ok?) ("tree_masked" . #t)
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
      (%put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_tree_promote"` (single-wave tree eval + 1CB direct commit).
(def (handle-http-mcone-tree-promote! pl meta sess mcone-promote-fn record-probe!)
  (let* ((blists (let ((b (%hg pl "branch_token_lists"))) (if (list? b) b '())))
         (nb     (length blists))
         (sel-b  (%hg pl "select_branch_index"))
         (sel-fn (and (fixnum? sel-b) (lambda (_bi _pt _tv) sel-b)))
         (t-unit (%flo (%hg pl "unit_wave_ms") 19.11)))
    (cond
     ((fx< nb 2)
      (%put*! meta `(("admitted" . #f) ("branch_count" . ,nb) ("reason" . "invalid_mcone_tree_branches")))
      (values #t "" "invalid_mcone_tree_branches" 0 0 0 meta))
     ((and (fixnum? sel-b) (or (fx< sel-b 0) (fx>= sel-b nb)))
      (%put*! meta `(("admitted" . #f) ("select_branch_index" . ,sel-b) ("branch_count" . ,nb)
                     ("reason" . "invalid_select_branch_index")))
      (values #t "" "invalid_select_branch_index" 0 0 0 meta))
     ((or (procedure? mcone-promote-fn) (mtl-graph-session-vector? sess))
      (let-values (((rc tot ro-m xb sel-out clen ncmp? next-tok b-idx ptoks tvals wms cms pre-p post-p)
                    (if (procedure? mcone-promote-fn)
                      (mcone-promote-fn blists sel-b)
                      (mtl-graph-session-eval-and-promote-mcone-tree!
                        sess (%fx (%hg pl "slot_id") 0)
                        (%fx (%hg pl "unified_floor") 0) blists
                        branch-selector-fn: sel-fn))))
        (let-values (((dom? gain)
                      (edvm-plan-single-wave-batch-leverage tot t-unit (flmax 0.001 (fl+ wms cms)))))
          (let ((ok? (and (fx= rc 0) (fx= xb 0) (fx> clen 0) (fx= post-p (fx+ pre-p clen)))))
            (when ok? (record-probe!))
            (%put*! meta `(("admitted" . ,ok?) ("tree_masked" . #t) ("promoted" . ,ok?)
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
      (%put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_forest_probe"` (disjoint multi-wave chunked Hybrid-GDN forest).
(def (handle-http-mcone-forest-probe! pl meta sess mcone-forest-fn record-probe!)
  (let* ((blists (let ((b (%hg pl "branch_token_lists"))) (if (list? b) b '())))
         (nb     (length blists))
         (t-unit (%flo (%hg pl "unit_wave_ms") 19.11)))
    (cond
     ((fx< nb 2)
      (%put*! meta `(("admitted" . #f) ("branch_count" . ,nb) ("reason" . "invalid_mcone_forest_branches")))
      (values #t "" "invalid_mcone_forest_branches" 0 0 0 meta))
     ((or (procedure? mcone-forest-fn) (mtl-graph-session-vector? sess))
      (let-values (((rc n-ch max-cn min-ro tot-xb bres best-b tot-ms pre-p post-p)
                    (if (procedure? mcone-forest-fn)
                      (mcone-forest-fn blists)
                      (mtl-graph-session-eval-mcone-forest!
                        sess (%fx (%hg pl "slot_id") 0)
                        (%fx (%hg pl "unified_floor") 0) blists))))
        (let* ((tot-br-nodes (let lp ((xs blists) (a 0)) (if (null? xs) a (lp (cdr xs) (fx+ a (if (list? (car xs)) (length (car xs)) 0))))))
               (ok? (and (fx= rc 0) (fx= tot-xb 0) (fx= (length bres) nb) (fx= pre-p post-p)))
               (gain (fl/ (fl* (exact->inexact (fxmax 1 (fx+ nb tot-br-nodes))) t-unit) (flmax 0.001 tot-ms))))
          (when ok? (record-probe!))
          (%put*! meta `(("admitted" . ,ok?) ("chunked_forest" . #t)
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
      (%put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_forest_promote"` (wide chunked forest + fast-path/general-path direct promotion).
(def (handle-http-mcone-forest-promote! pl meta sess mcone-forest-promote-fn record-probe!)
  (let* ((blists (let ((b (%hg pl "branch_token_lists"))) (if (list? b) b '())))
         (nb     (length blists))
         (sel-b  (%hg pl "select_branch_index"))
         (sel-fn (and (fixnum? sel-b) (lambda (_ord) sel-b)))
         (t-unit (%flo (%hg pl "unit_wave_ms") 19.11)))
    (cond
     ((fx< nb 2)
      (%put*! meta `(("admitted" . #f) ("branch_count" . ,nb) ("reason" . "invalid_mcone_forest_branches")))
      (values #t "" "invalid_mcone_forest_branches" 0 0 0 meta))
     ((and (fixnum? sel-b) (or (fx< sel-b 0) (fx>= sel-b nb)))
      (%put*! meta `(("admitted" . #f) ("select_branch_index" . ,sel-b) ("branch_count" . ,nb)
                     ("reason" . "invalid_select_branch_index")))
      (values #t "" "invalid_select_branch_index" 0 0 0 meta))
     ((or (procedure? mcone-forest-promote-fn) (mtl-graph-session-vector? sess))
      (let-values (((rc n-ch max-cn min-ro tot-xb sb sch fp? ex-fw clen ntok bres ems pms pre-p post-p cm dig)
                    (if (procedure? mcone-forest-promote-fn)
                      (mcone-forest-promote-fn blists sel-b)
                      (mtl-graph-session-eval-and-promote-mcone-forest!
                        sess (%fx (%hg pl "slot_id") 0)
                        (%fx (%hg pl "unified_floor") 0) blists
                        branch-selector-fn: sel-fn))))
        (let* ((tot-br-nodes (let lp ((xs blists) (a 0)) (if (null? xs) a (lp (cdr xs) (fx+ a (if (list? (car xs)) (length (car xs)) 0))))))
               (ok? (and (fx= rc 0) (fx= tot-xb 0) (fx= cm +mcone-promotion-full-cert-mask+)
                         (fx> clen 0) (fx= post-p (fx+ pre-p clen))))
               (tot-ms (fl+ ems pms))
               (gain (fl/ (fl* (exact->inexact (fxmax 1 (fx+ nb tot-br-nodes))) t-unit) (flmax 0.001 tot-ms))))
          (when ok? (record-probe!))
          (%put*! meta `(("admitted" . ,ok?) ("chunked_forest" . #t) ("promoted" . ,ok?)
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
      (%put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_beam_rollout"` (multi-round certified beam-tree rollout with Lean 4 digest chain).
(def (handle-http-mcone-beam-rollout! pl meta sess mcone-beam-rollout-fn record-probe!)
  (let* ((raw-rs (let ((r (%hg pl "rounds"))) (if (list? r) r '())))
         (specs  (let lp ((xs raw-rs) (acc '()))
                   (if (null? xs) (reverse acc)
                     (let ((e (car xs)))
                       (cond
                        ((hash-table? e)
                         (let ((bl (%hg e "branch_token_lists"))
                               (sb (%hg e "select_branch_index")))
                           (lp (cdr xs) (cons (cons (if (list? bl) bl '())
                                                    (if (fixnum? sb) sb #f)) acc))))
                        ((list? e)
                         (lp (cdr xs) (cons (cons e #f) acc)))
                        (else (lp (cdr xs) acc)))))))
         (nr     (length specs))
         (t-unit (%flo (%hg pl "unit_wave_ms") 19.11)))
    (cond
     ((fx< nr 1)
      (%put*! meta `(("admitted" . #f) ("round_count" . ,nr) ("reason" . "invalid_beam_rollout_rounds")))
      (values #t "" "invalid_beam_rollout_rounds" 0 0 0 meta))
     ((or (procedure? mcone-beam-rollout-fn) (mtl-graph-session-vector? sess))
      (let-values (((rc r-exec r-cert sp fp tot-comm last-tok rb? digs tel tot-ms)
                    (if (procedure? mcone-beam-rollout-fn)
                      (mcone-beam-rollout-fn specs)
                      (mtl-graph-session-run-mcone-beam-rollout!
                        sess (%fx (%hg pl "slot_id") 0)
                        (%fx (%hg pl "unified_floor") 0) specs))))
        (let* ((ok? (and (fx= rc 0) (not rb?) (fx= r-exec nr) (fx= r-cert nr)
                         (fx= fp (fx+ sp tot-comm)) (fx= (length digs) nr)))
               (tot-nodes (let lp ((xs specs) (a 0))
                            (if (null? xs) a
                              (let* ((bl (caar xs))
                                     (nb (length bl))
                                     (bn (let blp ((ys bl) (s 0)) (if (null? ys) s (blp (cdr ys) (fx+ s (if (list? (car ys)) (length (car ys)) 0)))))))
                                (lp (cdr xs) (fx+ a nb bn))))))
               (gain (fl/ (fl* (exact->inexact (fxmax 1 tot-nodes)) t-unit) (flmax 0.001 tot-ms))))
          (when ok? (record-probe!))
          (%put*! meta `(("admitted" . ,ok?) ("beam_rollout" . #t)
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
      (%put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_autonomous_search"` (self-expanding Top-K M-Cone beam-tree
;; search with closed-loop dead-basin orthogonal repulsion & Lean 4 digest chain).
(def (handle-http-mcone-autonomous-search! pl meta sess mcone-auto-fn record-probe!)
  (let* ((nr     (%fx (%hg pl "rounds") 2))
         (bw     (%fx (%hg pl "beam_width") 6))
         (depth  (%fx (%hg pl "lookahead_depth") 1))
         (mrep   (%fx (%hg pl "max_repulsions") 2))
         (slay   (%fx (%hg pl "steer_layer") 16))
         (alpha  (%flo (%hg pl "repulsion_alpha") 1.5))
         (gamma  (%flo (%hg pl "gamma") 0.5))
         (rpen   (%flo (%hg pl "rep_penalty") 1.5))
         (excl   (let ((e (%hg pl "exclude_tokens"))) (if (list? e) e '())))
         (t-unit (%flo (%hg pl "unit_wave_ms") 19.11)))
    (cond
     ((or (fx< nr 1) (fx< bw 2) (fx> bw 12) (not (or (fx= depth 1) (fx= depth 2))))
      (%put*! meta `(("admitted" . #f) ("rounds" . ,nr) ("beam_width" . ,bw)
                     ("lookahead_depth" . ,depth) ("reason" . "invalid_autonomous_search_params")))
      (values #t "" "invalid_autonomous_search_params" 0 0 0 meta))
     ((or (procedure? mcone-auto-fn) (mtl-graph-session-vector? sess))
      (let-values (((rc r-exec r-cert sp fp tcomm ctoks ltok rep-u bloat rb? digs tel tot-ms)
                    (if (procedure? mcone-auto-fn)
                      (mcone-auto-fn nr bw depth mrep alpha)
                      (mtl-graph-session-autonomous-mcone-search!
                        sess (%fx (%hg pl "slot_id") 0) (%fx (%hg pl "unified_floor") 0)
                        rounds: nr beam-width: bw lookahead-depth: depth
                        max-repulsions: mrep steer-layer: slay repulsion-alpha: alpha
                        gamma: gamma rep-penalty: rpen exclude-toks: excl))))
        (let* ((ok? (and (fx= rc 0) (not rb?) (fx= r-exec nr) (fx= r-cert nr)
                         (fx= bloat 0) (fx<= rep-u +mcone-autonomous-max-repulsions+)
                         (fx= fp (fx+ sp tcomm)) (fx= (length digs) nr)))
               (ser-eq (fx* nr (fx* bw (fx+ depth 1))))
               (gain   (fl/ (fl* (exact->inexact (fxmax 1 ser-eq)) t-unit) (flmax 0.001 tot-ms))))
          (when ok? (record-probe!))
          (%put*! meta `(("admitted" . ,ok?) ("autonomous_search" . #t)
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
      (%put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))

;; Action: `"mcone_zero_seed_search"` (zero-seed multi-root `M-Cone` forest
;; promotion with cross-round live UMA frontier forwarding & Lean 4 digests).
(def (handle-http-mcone-zero-seed-search! pl meta sess mcone-zs-fn record-probe!)
  (let* ((nr     (%fx (%hg pl "rounds") 2))
         (bw     (%fx (%hg pl "beam_width") 8))
         (mrep   (%fx (%hg pl "max_repulsions") 2))
         (slay   (%fx (%hg pl "steer_layer") 16))
         (alpha  (%flo (%hg pl "repulsion_alpha") 1.5))
         (gamma  (%flo (%hg pl "gamma") 0.5))
         (rpen   (%flo (%hg pl "rep_penalty") 1.5))
         (wrow   (%fx (%hg pl "warm_row_idx") 0))
         (awarm? (not (eq? (%hg pl "allow_warm_entry") #f)))
         (excl   (let ((e (%hg pl "exclude_tokens"))) (if (list? e) e '())))
         (t-unit (%flo (%hg pl "unit_wave_ms") 20.17)))
    (cond
     ((or (fx< nr 1) (fx< bw 2) (fx> bw 16))
      (%put*! meta `(("admitted" . #f) ("rounds" . ,nr) ("beam_width" . ,bw)
                     ("reason" . "invalid_zero_seed_search_params")))
      (values #t "" "invalid_zero_seed_search_params" 0 0 0 meta))
     ((or (procedure? mcone-zs-fn) (mtl-graph-session-vector? sess))
      (let-values (((rc r-exec r-cert warm? tot-s fwd-s rep-s sp fp tcomm ctoks ltok rep-u bloat rb? digs tel tot-ms)
                    (if (procedure? mcone-zs-fn)
                      (mcone-zs-fn nr bw mrep alpha awarm?)
                      (mtl-graph-session-zero-seed-mcone-search!
                        sess (%fx (%hg pl "slot_id") 0) (%fx (%hg pl "unified_floor") 0)
                        rounds: nr beam-width: bw max-repulsions: mrep steer-layer: slay
                        repulsion-alpha: alpha gamma: gamma rep-penalty: rpen
                        exclude-toks: excl warm-row-idx: wrow allow-warm-entry?: awarm?))))
        (let* ((ok? (and (fx= rc 0) (not rb?) (fx= r-exec nr) (fx= r-cert nr)
                         (fx= fwd-s 0) (fx= rep-s 0) (fx= bloat 0)
                         (or (not warm?) (fx= tot-s 0))
                         (fx<= rep-u +mcone-autonomous-max-repulsions+)
                         (fx= fp (fx+ sp tcomm)) (fx= (length digs) nr)))
               (ser-eq (fx* nr bw))
               (gain   (fl/ (fl* (exact->inexact (fxmax 1 ser-eq)) t-unit) (flmax 0.001 tot-ms))))
          (when ok? (record-probe!))
          (%put*! meta `(("admitted" . ,ok?) ("zero_seed_multi_root" . #t)
                         ("warm_entry" . ,warm?) ("total_seed_waves" . ,tot-s)
                         ("forwarded_seed_waves" . ,fwd-s) ("repulsion_seed_waves" . ,rep-s)
                         ("requested_rounds" . ,nr) ("rounds_executed" . ,r-exec)
                         ("certified_rounds" . ,r-cert) ("beam_width" . ,bw)
                         ("rolled_back" . ,rb?) ("start_pos" . ,sp) ("final_pos" . ,fp)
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
      (%put*! meta '(("admitted" . #f) ("reason" . "no_mcone_session_mounted")))
      (values #t "" "session_unmounted" 0 0 0 meta)))))
