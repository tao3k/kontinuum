;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite verifying Single-Authority Yuanxu Features:
;;;   1. `(emmu-kv +lineage-session)` (`LineageSessionIface`)
;;;   2. `(emmu-kv +prompt-prefix-cache)` (`PromptPrefixCacheIface`)
;;;   3. `(evolution +probationary-distiller)` live bridge projection over `host-share-pct`
;;;   4. Physical deletion of the three retired `server/` files.

(import :std/test
        (only-in :clan/poo/object .@ .o)
        :tao3k/kontinuum/runtime/residency/features/lineage-session/types
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session
        :tao3k/kontinuum/runtime/residency/features/lineage-session/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/types
        :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/cache
        :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/objects
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/types
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/distiller)

(export runtime-lineage-session-prompt-prefix-cache-features-pbt-test)

(def runtime-lineage-session-prompt-prefix-cache-features-pbt-test
  (test-suite "Single-Authority Runtime LineageSession/PromptPrefixCache PBT"

    (test-case "1. (emmu-kv +lineage-session) LineageSessionIface option projection is bounded"
      (let ((iface (.@ EmmuKvLineageSessionExports lineage-session-iface)))
        (check (LineageSessionIface? iface) => #t)
        (check (eq? (LineageSessionIface-session-ledger iface) (lineage-pool-session-ledger)) => #t)
        (check (fx>= (LineageSessionIface-pressure-suppressions iface) 0) => #t)
        (let-values (((w b cut vl ds)
                      (LineageSessionIface-spec-options iface (hash ("execution_mode" "ridge_cap")) #f)))
          (check w => -2)
          (check b => 1)
          (check cut => 0)
          (check vl => #f)
          (check ds => #f))
        ;; Property: any requested fixed window projects into [0, 63].
        (let lp ((i 0))
          (when (fx< i 64)
            (let-values (((w _b _c _v _d)
                          (LineageSessionIface-spec-options
                            iface (hash ("speculative_w" (fx* i 3))) #f)))
              (check (and (fx>= w 0) (fx<= w 63)) => #t))
            (lp (fx+ i 1))))
        ;; Opt-out is recorded per request and cleaned up exactly once.
        (parse-spec-options (hash ("disable_lineage_draft" #t)) "req-lineage-session-opt-out")
        (check (lineage-draft-disabled? "req-lineage-session-opt-out") => #t)
        (cleanup-lineage-draft-flag! "req-lineage-session-opt-out")
        (check (lineage-draft-disabled? "req-lineage-session-opt-out") => #f)))

    (test-case "2. (emmu-kv +prompt-prefix-cache) PromptPrefixCacheIface sweep keeps metrics coherent"
      (let ((iface (.@ EmmuKvPromptPrefixCacheExports prompt-prefix-cache-iface)))
        (check (PromptPrefixCacheIface? iface) => #t)
        (reset-subblock-prompt-cache-metrics!)
        (PromptPrefixCacheIface-sweep! iface #t 0)
        (let ((m (PromptPrefixCacheIface-metrics iface)))
          (check (hash-table? m) => #t)
          (check (hash-ref m "entries") => 0)
          (check (fx>= (hash-ref m "saved_prefill_tokens") 0) => #t)
          (check (fx>= (hash-ref m "pressure_suppressions") 0) => #t))))

    (test-case "3. (evolution +probationary-distiller) bridge projection is monotone in host share"
      (let lp ((share 0) (prev-mw 0))
        (when (fx<= share 120)
          (let-values (((mw en? sl k fmode)
                        (serving-config-proto->bridge-params
                          (.o (host-share-pct share) (slice-us 900)
                              (fact-projection-mode 'dfa-constrained) (k-max 4)))))
            (check (fx>= mw prev-mw) => #t)
            (check (and (fx>= mw (fx+ 6000 (fx* 10 220))) (fx<= mw (fx+ 6000 (fx* 100 220)))) => #t)
            (check en? => #t)
            (check sl => 900)
            (check k => 4)
            (check fmode => 'dfa-constrained)
            (lp (fx+ share 5) mw))))
      (let-values (((mw en? _sl _k _f) (serving-config-proto->bridge-params #f)))
        (check mw => 28000)
        (check en? => #t)))

    (test-case "4. Retired server files are physically deleted"
      (for-each
        (lambda (p) (check (file-exists? p) => #f))
        '("server/actor-protocol/features/epistemic-control/probationary-distiller.ss"
          "runtime/emmu-kv/features/kv-tiering-projection/lineage-pool.ss"
          "runtime/emmu-kv/features/kv-tiering-projection/prompt-prefix-cache.ss")))))
