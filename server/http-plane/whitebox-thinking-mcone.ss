;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/whitebox-thinking-mcone
;;; Plane:     Server.HttpPlane (Pure-Scheme Online HTTP Action Handlers for
;;;            Tree-Masked `M-Cone` Probing, Single-CB Winning-Branch Direct
;;;            Promotion, and Chunked Multi-Wave Hybrid-GDN Forest Probing;
;;;            `< 180 LOC`, zero C/FFI).

(import :tao3k/kontinuum/runtime/edvm/whitebox-leverage-compiler
        :tao3k/kontinuum/models/mtl-graph/session-lineage
        :tao3k/kontinuum/models/mtl-graph/whitebox-repulsion-session
        :tao3k/kontinuum/models/mtl-graph/mcone-tree-promotion)

(export
  handle-http-mcone-tree-probe!
  handle-http-mcone-tree-promote!
  handle-http-mcone-forest-probe!)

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

;; Action: `"mcone_tree_promote"` (single-wave tree eval + 1CB winning-branch commit).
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
      (let-values (((rc tot ro-m xb win-b clen ncmp? next-tok b-idx ptoks tvals wms cms pre-p post-p)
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
                           ("winning_branch_index" . ,win-b) ("committed_len" . ,clen)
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
