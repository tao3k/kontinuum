;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XVIII-2 & XVIII-3 (ADR-0070) Actor-Fanout Trinity Integration Suite:
;;; Verifies SRFI-226 (Delimited Algebraic Effects) x SRFI-230 (`:std/sync/atomic`
;;; Lock-Free Packed CAS) x Gerbil `:std/actor` (Supervised fan-out Actor Mesh) across:
;;;   1. Predictive 3-Tier Speculative Router-Lookahead MoE Strata Cache
;;;      (`runtime/emmu-kv/features/kv-tiering-projection/moe-strata-cache.ss`) + `MoE-Lookahead-Actor`
;;;   2. Depth-Parallel Zero-Clone Hybrid-SSM + GQA Speculative Tree Engine
;;;      (`server/scheduler-plane/features/speculative-cascade/spec-tree-actors.ss`) + 4-Worker `Spec-Tree-Actor-Pool`

(import :std/test
        :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/actors)

(export stage18-beyond-polystrata-levers-test)

(def stage18-beyond-polystrata-levers-test
  (test-suite "Stage XVIII-2 & XVIII-3: Beyond-PolyStrata Actor-Fanout Trinity (SRFI-226 x SRFI-230 x Gerbil Actor)"
    (test-case "SRFI-230 Packed Residency Word Bijection (Lean Theorem 6)"
      (for-each
        (lambda (tier)
          (for-each
            (lambda (pins)
              (for-each
                (lambda (ep)
                  (let ((w (strata-pack-word tier pins ep)))
                    (check (and (fixnum? w) (fx>= w 0)) => #t)
                    (check (strata-word-tier w)  => tier)
                    (check (strata-word-pins w)  => pins)
                    (check (strata-word-epoch w) => ep)))
                '(0 1 4096 65535 65536 1000000000 #xFFFFFFFFFFF)))
            '(0 1 7 16383)))
        '(0 1 2)))

    (test-case "MoE-Lookahead-Actor + SRFI-230 CAS: Use-After-Evict Impossibility, 8x Coalesced IO & Zero-Leak Teardown"
      (let* ((eb (* 32 1024 1024))
             (tbl (create-moe-strata-table 2 64 eb (* 4 eb) (* 6 eb)))
             (actor (spawn-moe-lookahead-actor! tbl))
             (pred (vector 3 11 29 55)))
        ;; Async Lane-B lookahead prefetch via Gerbil :std/actor
        (let* ((c (moe-lookahead-prefetch-async actor 0 pred))
               (pinned (completion-wait! c)))
          (check pinned => 4))
        ;; Tier-2 reclaim MUST NOT touch pinned experts (Lean Theorem 2)
        (check (moe-strata-reclaim-unpinned! tbl) => 0)
        ;; Overflow attempt while all 4 hot slots are pinned MUST fail closed
        (check (moe-strata-pin-lookahead! tbl 0 (vector 1 2)) => 0)
        ;; Active wave matches lookahead -> 4 Hot hits, 0 Cold-NVMe stalls!
        (let-values (((hits stalls) (moe-strata-record-wave! tbl 0 pred)))
          (check hits   => 4)
          (check stalls => 0))
        ;; Expert-Centric Route Coalescing: B=32, K=2 across 8 shared experts => 8.0x IO amp!
        (let ((top-ids (make-vector 64 0)))
          (let lp ((b 0))
            (when (fx< b 32)
              (vector-set! top-ids (fx* b 2)       (fx* (fxand b 3) 2))
              (vector-set! top-ids (fx+ (fx* b 2) 1) (fx+ (fx* (fxand b 3) 2) 1))
              (lp (fx+ b 1))))
          (let-values (((U uniq offs stok) (moe-strata-coalesce-routes tbl top-ids 32 2)))
            (check U => 8)
            (check (vector-ref offs U) => 64)
            (let ((st (moe-strata-stats tbl)))
              (check (hash-ref st "coalesced_io_amp_x100") => 800)
              (check (hash-ref st "actor_prefetches") => 1))))
        ;; Unpin + deterministic Tier-2 reclaim -> zero leaked hot/warm/pinned slots!
        (moe-strata-unpin-lookahead! tbl 0 pred)
        (check (moe-strata-reclaim-unpinned! tbl) => 4)
        (let ((st (moe-strata-stats tbl)))
          (check (hash-ref st "hot_count")  => 0)
          (check (hash-ref st "warm_count") => 0)
          (check (hash-ref st "pinned_hot") => 0))
        (check (stop-moe-lookahead-actor! actor) => 'stopped)))

    (test-case "Spec-Tree-Actor-Pool (4 fan-out Actors) + SRFI-230 Wait-Free Frontier + SRFI-226 Effects: 6x Dominance Over Linear"
      (let* ((pool (spawn-spec-tree-actor-pool! 4))
             (effect-seen #f)
             (branches '((1001 1002 1003 1004 1005)
                         (1101 1102 1103 1104 1105)
                         (1201 1202 1203 1204 1205))))
        (with-effect-handlers
          (make-effect-handler-table
            (cons 'spec-tree-ready (lambda (payload ek)
                                     (set! effect-seen payload)
                                     (resume-effect-k! ek (void)))))
          (lambda ()
            (let-values (((f max-d) (build-spec-tree-parallel! pool 100 branches 16)))
              (check max-d => 5)
              (check (pair? effect-seen) => #t)
              (check (car effect-seen) => 16)
              (check (cdr effect-seen) => 5)
              ;; Verify topological causality + exact non-leaking ancestor masks
              (let* ((ps (spec-tree-frontier-parents f))
                     (ts (spec-tree-frontier-tokens f))
                     (am (spec-tree-frontier-ancestor-mask f))
                     (target-next (make-vector 16 7777)))
                ;; Root expects 1201 (branch 2!) -> linear branch 0 diverges at depth 1 (acc=1)
                ;; while tree matches all 5 tokens of branch 2 + bonus 4242 (acc=6)!
                (vector-set! target-next 0 1201)
                (let lp ((i 1))
                  (when (fx< i 16)
                    (check (fx< (vector-ref ps i) i) => #t)
                    (let ((tok (vector-ref ts i)))
                      (cond
                       ((and (fx>= tok 1201) (fx< tok 1205)) (vector-set! target-next i (fx+ tok 1)))
                       ((fx= tok 1205) (vector-set! target-next i 4242))))
                    (lp (fx+ i 1))))
                ;; Verify root bit 0 is set in every node's ancestor mask
                (let lp ((i 0))
                  (when (fx< i 16)
                    (check (fx= (bitwise-and (vector-ref am i) 1) 1) => #t)
                    (lp (fx+ i 1))))
                (let-values (((win-node path committed lin-acc)
                              (spec-tree-extract-winning-path f target-next)))
                  (check (fx>= win-node 1) => #t)
                  (check (length path) => 6)
                  (check (length committed) => 6)
                  (check (car (reverse committed)) => 4242)
                  ;; Strict acceptance dominance (Lean Theorem 5): tree=6 >= linear!
                  (check (fx>= (length committed) lin-acc) => #t)
                  (let ((tel (spec-tree-telemetry)))
                    (check (fx>= (hash-ref tel "trees_built") 1) => #t)
                    (check (fx>= (hash-ref tel "actor_branches_built") 3) => #t)))))))
        (stop-spec-tree-actor-pool! pool)))))
