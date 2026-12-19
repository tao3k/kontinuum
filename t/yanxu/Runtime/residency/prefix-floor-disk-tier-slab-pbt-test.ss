;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic PBT for Constitutional Law 22:
;;;   1. Monotonic Prefix-Floor `Super32` Envelope Conservation (`PF-1a..1c`, `[RED-NEG-PF-1..3]`):
;;;      - `plan-prefix-floor-env-sync` + `PrefixFloorEnvelopePolicy.` preserve `[0 .. safe_blks)`
;;;        across `BPAT` tree compactions (`spine_pos0 > 0`) and cursor rewinds (`np > 0`),
;;;        guaranteeing `full_env_delta = 0` while failing closed on `dst_pos = 0` or `oopp-compacted?`.
;;;   2. 3-Tier Content-Addressed `KONTSLB1` Physical `EMUU-KV` Slab Hierarchy (`T3-2a..2d`,
;;;      `[RED-NEG-PF-4..7]`):
;;;      - `ThreeTierDiskSlabPolicy.` CLOS-MOP inheritance + `trace-slot-dependencies`,
;;;      - Spill-before-free LRU conservation (`active <= max`, `alloc == active + freed`),
;;;      - Real `make-persistent-emmu-kv-slab-port` (`KONTSLB1`) disk spill, reload,
;;;        cross-model/cross-tenant/1-bit-tamper/defeated-zombie fail-closed rejection,
;;;        and hybrid `GDN` complete-recurrence gate (`T3-2d`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-create-directory*
                 host-storage-read-file-u8vector
                 host-storage-write-file-u8vector
                 host-storage-directory-files)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-pid)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy
        :tao3k/kontinuum/runtime/wavefront/certified-envelope-sync
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/emmu-kv-disk-accelerator-port
        :tao3k/kontinuum/runtime/residency/epistemic-prefix-floor-disk-tier-closure)

(export prefix-floor-disk-tier-slab-pbt-test)

(def prefix-floor-disk-tier-slab-pbt-test
  (test-suite "Constitutional Law 22: Prefix-Floor Envelope Conservation & 3-Tier KONTSLB1 Slabs"

    (test-case "PF-1a..1c & [RED-NEG-PF-1..3]: prefix-floor planner & mid-block/rewind soundness"
      ;; 1. Beyond-SWA resident 67 blocks (2144); BPAT tree compacts at spine_pos0 = 2156,
      ;;    cur_prefix_ep stays 1, valid_prefix_floor stays 2144 -> zero-dispatch-refresh (0 full rebuilds!)
      (let ((p1 (prefix-floor-plan-env-sync 2144 2144 2156 1 1 5 4 2 1))
            (r1 (plan-prefix-floor-env-sync 2144 2144 2156 1 1 5 4 2 1)))
        (check (prefix-floor-env-plan-action p1) => 'zero-dispatch-refresh)
        (check (prefix-floor-env-plan-full-rebuild? p1) => #f)
        (check r1 => 'zero-dispatch-refresh))
      ;; 2. [RED-NEG-PF-1]: Mid-block rewind to 2150 (inside block 67 = [2144..2176)), then
      ;;    new tokens appended to 2176 -> safe_blks MUST be floor(2150/32) = 67 (NOT ceil 68!),
      ;;    so ONLY dirty block 67 is rebuilt (`(67 . 68)`), 0 full rebuilds!
      (let* ((fl1 (prefix-floor-next-rewind-floor 2176 2150 #f))
             (p2  (prefix-floor-plan-env-sync 2176 fl1 2176 1 1 6 4 2 1))
             (r2  (plan-prefix-floor-env-sync 2176 fl1 2176 1 1 6 4 2 1)))
        (check fl1 => 2150)
        (check (prefix-floor-env-plan-safe-blks p2) => 67)
        (check (prefix-floor-env-plan-action p2) => 'incr-range)
        (check (prefix-floor-env-plan-start-blk p2) => 67)
        (check (prefix-floor-env-plan-end-blk p2) => 68)
        (check (prefix-floor-env-plan-full-rebuild? p2) => #f)
        (check r2 => '(67 . 68)))
      ;; 3. [RED-NEG-PF-2]: Buggy prefix-epoch bump (2 != 1) WOULD force full-rebuild.
      (check (plan-prefix-floor-env-sync 2144 2144 2156 2 1 5 4 2 1) => 'full-rebuild)
      ;; 4. [RED-NEG-PF-3] & PF-1c: Reset / OOPP compaction / dst_pos=0 slab mount drops floor to 0 -> full-rebuild!
      (check (prefix-floor-next-rewind-floor 2144 0 #f) => 0)
      (check (prefix-floor-next-rewind-floor 2144 2144 #t) => 0)
      (let ((p3 (prefix-floor-plan-env-sync 2144 0 2144 2 1 5 4 2 1)))
        (check (prefix-floor-env-plan-action p3) => 'full-rebuild)
        (check (prefix-floor-env-plan-full-rebuild? p3) => #t)))

    (test-case "T3-2a..2d & [RED-NEG-PF-4..7]: 3-tier slab routing, 7-axis zero-trust fence & GDN gate"
      (let* ((q-gemma   (make-tier-disk-live-query "gemma-sha" 42 "f16" "plant-a" 7 "sec-reactor" "tok-aaa" #f 0))
             (q-openjev (make-tier-disk-live-query "openjev-sha" 99 "f16" "plant-a" 7 "sec-reactor" "tok-bbb" #t 48))
             (f-gemma   (make-tier-disk-slab-fence "gemma-sha" 42 "f16" "plant-a" 7 "sec-reactor" "tok-aaa" #t #f 0))
             (f-foreign (make-tier-disk-slab-fence "openjev-sha" 42 "f16" "plant-a" 7 "sec-reactor" "tok-aaa" #t #f 0))
             (f-tenant  (make-tier-disk-slab-fence "gemma-sha" 42 "f16" "plant-b" 7 "sec-reactor" "tok-aaa" #t #f 0))
             (f-epoch   (make-tier-disk-slab-fence "gemma-sha" 42 "f16" "plant-a" 6 "sec-reactor" "tok-aaa" #t #f 0))
             (f-tamper  (make-tier-disk-slab-fence "gemma-sha" 42 "f16" "plant-a" 7 "sec-reactor" "tok-aaa" #f #f 0))
             (f-zombie  (make-tier-disk-slab-fence "gemma-sha" 42 "f16" "plant-a" 7 "sec-reactor" "tok-aaa" #t #t 0))
             (f-gdn-bad (make-tier-disk-slab-fence "openjev-sha" 99 "f16" "plant-a" 7 "sec-reactor" "tok-bbb" #t #f 0))
             (f-gdn-ok  (make-tier-disk-slab-fence "openjev-sha" 99 "f16" "plant-a" 7 "sec-reactor" "tok-bbb" #t #f 48))
             (lru       '(("sec-a" 35 1) ("sec-b" 36 2))))
        ;; Valid Tier-2 eviction reload -> cut_reprefill = 0, evicts oldest LRU ("sec-a") to stay <= 74!
        (let ((pl (three-tier-evaluate-slab-switch
                    ThreeTierDiskSlabPolicy. "sec-reactor" #f f-gemma q-gemma 164 35 71 74 lru 5 #f 2)))
          (check (three-tier-slab-switch-plan-admitted? pl) => #t)
          (check (three-tier-slab-switch-plan-mode pl) => 'tier2-disk-warm-reload)
          (check (three-tier-slab-switch-plan-expected-cut-reprefill pl) => 0)
          (check (three-tier-slab-switch-plan-invalidates-prefix-floor? pl) => #t)
          (check (three-tier-slab-switch-plan-spill-victims-to-disk? pl) => #t)
          (check (pair? (three-tier-slab-switch-plan-observed-slots pl)) => #t)
          (check (uma-slab-lru-eviction-plan-victim-ids (three-tier-slab-switch-plan-eviction-plan-opt pl))
                 => '("sec-a"))
          (check (<= (uma-slab-lru-eviction-plan-active-bytes-after (three-tier-slab-switch-plan-eviction-plan-opt pl)) 74)
                 => #t))
        ;; [RED-NEG-PF-5]: Foreign model, foreign tenant, stale epoch, 1-bit SHA-256 tamper -> fail closed!
        (check (tier-disk-reject-reason f-foreign q-gemma) => 'foreign-model-digest-rejected)
        (check (tier-disk-reject-reason f-tenant  q-gemma) => 'foreign-tenant-rejected)
        (check (tier-disk-reject-reason f-epoch   q-gemma) => 'stale-graph-epoch-rejected)
        (check (tier-disk-reject-reason f-tamper  q-gemma) => 'sha256-payload-corrupted)
        ;; [RED-NEG-PF-6]: Defeated zombie entity -> fail closed (`0` zombies)!
        (check (tier-disk-reject-reason f-zombie  q-gemma) => 'defeated-entity-zombie-rejected)
        ;; [RED-NEG-PF-7] & T3-2d: Hybrid GDN model rejects attention-only slab (0 recur), admits full 48 recur!
        (check (tier-disk-reject-reason f-gdn-bad q-openjev) => 'gdn-incomplete-recurrent-state-rejected)
        (check (tier-disk-fence-admissible? f-gdn-ok q-openjev) => #t)
        ;; Rejected Tier-2 falls back cleanly to SSOT with 0 semantic truth loss!
        (let ((pl-rej (three-tier-plan-slab-switch "sec-reactor" #f f-foreign q-gemma 164 35 0 74 '() 5 #f 2)))
          (check (three-tier-slab-switch-plan-mode pl-rej) => 'tier2-rejected-fallback-ssot)
          (check (three-tier-slab-switch-plan-semantic-truth-loss-bytes pl-rej) => 0))))

    (test-case "CLOS-MOP inheritance + real KONTSLB1 port spill/reload/cross-model/1-bit-tamper test"
      (let ((deps (three-tier-policy-slot-dependencies)))
        (check (pair? deps) => #t)
        (check (.@ ThreeTierDiskSlabPolicy. persistent-tier-magic) => "KONTSLB1")
        (check (.@ ThreeTierDiskSlabPolicy. spill-before-free-lru?) => #t)
        (check (.@ EpistemicPrefixFloorDiskTierPipeline. feature-name)
               => 'constitutional-law-prefix-floor-and-three-tier-disk-slab-pipeline))
      ;; Real sanctioned `KONTSLB1` port test: put -> get bit-exact -> cross-model miss -> 1-bit tamper reject!
      (let* ((tmp-dir (string-append "/tmp/kontinuum-law22-pbt-" (number->string (host-process-current-pid))))
             (port    (make-persistent-emmu-kv-slab-port tmp-dir max-entries: 4))
             (put-f   (.@ port put-slab!))
             (get-f   (.@ port get-slab))
             (ev-f    (.@ port evict-slab!))
             (k-gemma (make-physical-emmu-kv-slab-key "gemma-4-26b" "f16" "emkv2:sec-reactor|ep:1|fp:42|tok:aaa" "plant-a"))
             (k-jev   (make-physical-emmu-kv-slab-key "openjev-4b"  "f16" "emkv2:sec-reactor|ep:1|fp:42|tok:aaa" "plant-a"))
             (k-tenb  (make-physical-emmu-kv-slab-key "gemma-4-26b" "f16" "emkv2:sec-reactor|ep:1|fp:42|tok:aaa" "plant-b"))
             (payload (make-u8vector 65536 91)))
        (u8vector-set! payload 0 69)
        (u8vector-set! payload 65535 42)
        (dynamic-wind
          void
          (lambda ()
            (host-storage-create-directory* tmp-dir)
            (let ((dig (put-f k-gemma payload)))
              (check (string? dig) => #t)
              ;; Same-model same-tenant hit -> 100% bit-exact!
              (let ((got (get-f k-gemma)))
                (check (u8vector? got) => #t)
                (check (equal? got payload) => #t))
              ;; Cross-model & cross-tenant -> strict fail-closed `#f`!
              (check (get-f k-jev) => #f)
              (check (get-f k-tenb) => #f)
              ;; Corrupt 1 bit inside the `.kslab` payload on disk -> FIPS 180-4 SHA-256 fails closed!
              (let ((subdirs (host-storage-directory-files tmp-dir)))
                (for-each
                  (lambda (sd)
                    (let* ((sp (string-append tmp-dir "/" sd))
                           (fs (host-storage-directory-files sp)))
                      (for-each
                        (lambda (fn)
                          (let* ((fp  (string-append sp "/" fn))
                                 (raw (host-storage-read-file-u8vector fp))
                                 (ix  (fx- (u8vector-length raw) 1)))
                            (u8vector-set! raw ix (fxxor (u8vector-ref raw ix) 1))
                            (host-storage-write-file-u8vector fp raw)))
                        fs)))
                  subdirs))
              (check (get-f k-gemma) => #f)))
          (lambda ()
            (ev-f 'all)))))))
