;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture:
;;; Compositional Shadow-DRAM & 3-Tier Epistemic Cascade Fabric (`REQ-DELC-40`, `RT-111..RT-117`).

(import :std/test
        :std/sync/atomic
        :std/sync/completion
        (only-in :clan/poo/object .call .@)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/delc-right-affine-algebra
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage
        :tao3k/kontinuum/runtime/residency/dram-compositional-frame-fabric
        :tao3k/kontinuum/runtime/residency/dram-tier-cascade-coordinator
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/offload
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/http-plane/features/residency-bootstrap/bootstrap)

(export compositional-shadow-dram-test)

(def (%make-test-gdn-cartridge id dtag pseal diag offdiag b0 b1)
  (let ((a (make-f32vector 256 0.0))
        (b (make-f32vector 256 0.0)))
    (let lp ((i 0))
      (when (fx< i 16)
        (f32vector-set! a (fx+ (fx* i 16) i) diag)
        (when (fx< (fx+ i 1) 16)
          (f32vector-set! a (fx+ (fx* i 16) (fx+ i 1)) offdiag))
        (f32vector-set! b (fx+ (fx* i 16) 0) b0)
        (f32vector-set! b (fx+ (fx* i 16) 1) b1)
        (lp (fx+ i 1))))
    (make-sealed-gdn-cartridge id dtag pseal 1 16 16 16 #f a b (list id))))

(def (%f64-norm2 v)
  (let ((n (f64vector-length v)))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i n)
        (flsqrt acc)
        (let ((x (f64vector-ref v i)))
          (lp (fx+ i 1) (fl+ acc (fl* x x))))))))

(def compositional-shadow-dram-test
  (test-suite "compositional-shadow-dram (REQ-DELC-40, RT-111..RT-117)"

    (test-case "RT-112: Exact (bid, gen) verified CoW shadow matching rejects mutated HBM seq"
      (let* ((arena (emmu-arena-create 16 128))
             (seq1  (emmu-seq-create arena 8)))
        (unwind-protect
          (begin
            (emmu-arena-dram-set-pool-config! arena 16 0)
            (emmu-arena-dram-set-cow-dedup! arena 1)
            (let ((b0 (emmu-seq-append-new-block! seq1))
                  (b1 (emmu-seq-append-new-block! seq1))
                  (buf (make-u8vector 128 77)))
              (check (fx>= b0 0) => #t)
              (check (fx>= b1 0) => #t)
              (emmu-slab-write-bytes! arena b0 buf 0 128)
              (emmu-slab-write-bytes! arena b1 buf 0 128))
            (let ((off (emmu-seq-offload-to-dram seq1)))
              (check (dram-offload-seq? off) => #t)
              ;; Restore into live HBM while retaining `off` as clean CoW shadow!
              (let ((restored (emmu-seq-restore-from-dram arena off 8)))
                (check (emmu-seq? restored) => #t)
                ;; Exact 1:1 `(bid, gen)` mirror match succeeds -> eligible for Zero-Copy Shadow Re-Drop!
                (check (emmu-offload-seq-matches-hbm-seq? arena off restored) => #t)
                ;; Append a new block to `restored` -> shadow MUST fail-closed (`#f`), preventing stale revert!
                (emmu-seq-append-new-block! restored)
                (check (emmu-offload-seq-matches-hbm-seq? arena off restored) => #f)
                (emmu-seq-release-all! restored))
              (emmu-offload-seq-destroy! off)))
          (emmu-arena-destroy! arena))))

    (test-case "RT-113: Position-independent Pre-RoPE composition, equidistant PAR RoPE & < 800 bps seam gate"
      (let ((cf (make-dram-compositional-frame-fabric floor-budget-bytes: (* 16 1048576))))
        (unwind-protect
          (let ((lm-spine (f64vector 1.0 0.0 0.5 -0.5))
                (lm-a     (f64vector 0.8 0.6 -0.3 0.4))
                (lm-b     (f64vector -0.6 0.8 0.2 0.9))
                (lm-f     (f64vector 0.25 0.75 0.5 0.1)))
            (let-values (((st1 _g1) (.call cf .register-prerope-frame! "spine-0" "h-spine-0" "dom-A" "seal-1" 256 4096 lm-spine '(sym0)))
                         ((st2 _g2) (.call cf .register-prerope-frame! "doc-A"   "h-doc-A"   "dom-A" "seal-1" 512 8192 lm-a '(symA)))
                         ((st3 _g3) (.call cf .register-prerope-frame! "doc-B"   "h-doc-B"   "dom-A" "seal-1" 512 8192 lm-b '(symB)))
                         ((st4 _g4) (.call cf .register-prerope-frame! "front-0" "h-front-0" "dom-A" "seal-1" 128 2048 lm-f '(symF))))
              (check st1 => 'ok)
              (check st2 => 'ok)
              (check st3 => 'ok)
              (check st4 => 'ok))
            ;; Compose in permuted order [spine-0, doc-B, doc-A, front-0] with 50/1408 seam tokens (~355 bps < 800 bps)
            (let-values (((st layout rotated seam-bps)
                          (.call cf .compose-prerope-sequence
                                 '(("spine-0" . spine) ("doc-B" . par-sibling) ("doc-A" . par-sibling) ("front-0" . frontier))
                                 "dom-A" "seal-1" 50)))
              (check st => 'composed)
              (check (< seam-bps 800) => #t)
              (check (length layout) => 4)
              ;; Commutative PAR siblings (`doc-B`, `doc-A`) MUST share identical `virtual-start` (zero recency bias!)
              (let ((sp-b (list-ref layout 1))
                    (sp-a (list-ref layout 2))
                    (sp-f (list-ref layout 3)))
                (check (delc-rope-span-virtual-start sp-b) => (delc-rope-span-virtual-start sp-a))
                (check (> (delc-rope-span-virtual-start sp-f) (delc-rope-span-virtual-start sp-b)) => #t))
              ;; Relative RoPE rotation strictly preserves Euclidean norm!
              (let ((rot-a (cdr (assoc "doc-A" rotated))))
                (check (< (flabs (fl- (%f64-norm2 rot-a) (%f64-norm2 lm-a))) 1e-6) => #t)))
            ;; RT-113 Adversarial 1: Seam tokens >= 8% (120/1408 = 852 bps >= 800 bps) MUST fail closed!
            (let-values (((st _l _r bps)
                          (.call cf .compose-prerope-sequence
                                 '(("spine-0" . spine) ("doc-A" . par-sibling))
                                 "dom-A" "seal-1" 80)))
              (check st => 'full-recompute-fallback)
              (check (>= bps 800) => #t))
            ;; RT-113 Adversarial 2: Cross-tenant domain mismatch MUST be rejected fail-closed!
            (let-values (((st _l _r _bps)
                          (.call cf .compose-prerope-sequence
                                 '(("spine-0" . spine) ("doc-A" . par-sibling))
                                 "dom-EVIL" "seal-1" 10)))
              (check st => 'domain-mismatch)))
          (.call cf .close!))))

    (test-case "RT-114: Ordered non-commutative GDN (A_D, B_D) DRAM cartridges & spectral stability gate"
      (let ((cf (make-dram-compositional-frame-fabric floor-budget-bytes: (* 16 1048576))))
        (unwind-protect
          (let ((c1 (%make-test-gdn-cartridge "gdn-1" 1001 "seal-1" 0.6 0.0 0.2 0.1))
                (c2 (%make-test-gdn-cartridge "gdn-2" 1001 "seal-1" 0.7 0.2 0.4 -0.2))
                (bad (%make-test-gdn-cartridge "gdn-bad" 1001 "seal-1" 2.5 0.0 0.1 0.0)))
            ;; Unstable spectral cartridge (`rho > 1.0`) MUST be rejected fail-closed!
            (let-values (((st-bad _g) (.call cf .register-gdn-cartridge! bad #f)))
              (check st-bad => 'spectral-unstable))
            (let-values (((s1 _g1) (.call cf .register-gdn-cartridge! c1 #f))
                         ((s2 _g2) (.call cf .register-gdn-cartridge! c2 #t))) ;; Q8 4x compressed!
              (check s1 => 'ok)
              (check s2 => 'ok))
            ;; Ordered composition `(c1 |> c2)` vs reversed `(c2 |> c1)` MUST stay non-commutative!
            (let-values (((ok12 m12) (.call cf .compose-gdn-chain '("gdn-1" "gdn-2") 1001 "seal-1"))
                         ((ok21 m21) (.call cf .compose-gdn-chain '("gdn-2" "gdn-1") 1001 "seal-1")))
              (check ok12 => 'ok)
              (check ok21 => 'ok)
              (check (gdn-algebraic-cartridge? m12) => #t)
              (check (not (string=? (gdn-cartridge-content-seal m12) (gdn-cartridge-content-seal m21))) => #t))
            ;; Cross-tenant GDN composition MUST be rejected!
            (let-values (((ok-evil _m) (.call cf .compose-gdn-chain '("gdn-1" "gdn-2") 9999 "seal-1")))
              (check ok-evil => 'domain-mismatch)))
          (.call cf .close!))))

    (test-case "RT-115: Speculative Draft<->Target zero-copy DRAM share, CoD tail zero-leak & deferred retire"
      (let ((cf (make-dram-compositional-frame-fabric floor-budget-bytes: 65536)))
        (unwind-protect
          (begin
            (let-values (((st _g) (.call cf .register-prerope-frame!
                                         "shared-base" "h-base" "dom-A" "seal-1" 256 16384
                                         (f64vector 1.0 0.0 0.0 1.0))))
              (check st => 'ok))
            ;; Target verifier pins shared base frame; Draft forks isolated branch with private CoD tail
            (let-values (((lst lease) (.call cf .acquire-spec-share-lease! "shared-base" 'target))
                         ((fst _br)   (.call cf .fork-spec-branch! "spec-br-1" "shared-base" 4096)))
              (check lst => 'ok)
              (check fst => 'ok)
              (check (.call cf .append-spec-tail! "spec-br-1" 4096 32) => 'ok)
              (let ((snap1 (.call cf .snapshot)))
                (check (hash-ref snap1 "spec_tail_bytes") => 8192))
              ;; Retire shared base frame while target & draft still pinned -> MUST defer reclaim!
              (let-values (((rst freed0) (.call cf .retire-prerope-frame! "shared-base")))
                (check rst => 'deferred-until-unpin)
                (check freed0 => 0))
              ;; Reject draft branch -> reclaims 100% of private tail (8192B), base STILL pinned by target!
              (let-values (((rj-st rj-freed) (.call cf .reject-spec-branch! "spec-br-1")))
                (check rj-st => 'rejected)
                (check rj-freed => 8192)
                (let ((snap2 (.call cf .snapshot)))
                  (check (hash-ref snap2 "spec_tail_bytes") => 0)
                  (check (hash-ref snap2 "prerope_bytes") => 16384)))
              ;; Target releases lease -> triggers deferred base reclaim; duplicate release is idempotent (`0`)!
              (check (.call cf .release-spec-share-lease! lease) => 16384)
              (check (.call cf .release-spec-share-lease! lease) => 0)
              (let ((snap3 (.call cf .snapshot)))
                (check (hash-ref snap3 "total_used_bytes") => 0)
                (check (hash-ref snap3 "deferred_reclaims") => 1))))
          (.call cf .close!))))

    (test-case "RT-112/RT-116: Unified 3-tier NVMe <-> Ping-Pong DRAM <-> HBM cascade, shadow-first reclaim & atomic rollback"
      (let* ((arb (make-cross-plane-memory-arbitrator (* 8 1048576) (* 2 1048576) (* 4 1048576) (* 2 1048576)))
             (tc  (make-dram-tier-cascade-coordinator
                    floor-budget-bytes: (* 2 1048576)
                    bank-bytes: 65536
                    arbitrator: arb)))
        (unwind-protect
          (let ((scores (f64vector 0.9 0.8 0.1 0.95 0.2 0.85 0.05 0.7))
                (payloads (list->vector
                            (map (lambda (i) (make-u8vector 4096 (+ 10 i)))
                                 '(0 1 2 3 4 5 6 7)))))
            (check (.call tc .register-hbm-sequence! "seq-1" 8 4096 scores 2) => 'ok)
            (check (.call tc .attach-clean-dram-shadow! "seq-1") => 'ok)
            ;; Register seq-2 also dual-shadowed to verify Stage-1 shadow-first shedding
            (check (.call tc .register-hbm-sequence! "seq-2" 4 4096 (f64vector 1.0 0.5 0.4 0.3) 2) => 'ok)
            (check (.call tc .attach-clean-dram-shadow! "seq-2") => 'ok)
            ;; RT-112: Zero-Copy Instant Shadow Re-Drop (`0` bytes copied!)
            (let-values (((st copied) (.call tc .drop-hbm-to-dram! "seq-1" 1)))
              (check st => 'zero-copy-shadow-redrop)
              (check copied => 0))
            ;; Stale epoch drop MUST be rejected fail-closed!
            (let-values (((st-stale _c) (.call tc .drop-hbm-to-dram! "seq-2" 999)))
              (check st-stale => 'stale-epoch))
            ;; Stage-1 pressure reclamation sheds clean dual-shadow (`seq-2`) first (`0` recompute loss!)
            (let-values (((rst rfreed) (.call tc .reclaim-dram-under-pressure! 16384)))
              (check rst => 'shadow-shed)
              (check rfreed => 16384))
            ;; RT-116: Demote `seq-1` DRAM -> NVMe (retaining `< 2%` landmarks + Merkle digests)
            (let-values (((dst dfreed) (.call tc .demote-dram-to-nvme! "seq-1" payloads)))
              (check dst => 'demoted-to-nvme)
              (check dfreed => 32768))
            ;; Adversarial mid-flight digest corruption on slab 3 -> MUST rollback atomically with `0` orphan DRAM slabs!
            (let ((snap-before (.call tc .snapshot)))
              (let-values (((pst _picked pbytes)
                            (.call tc .promote-nvme-selective-to-dram!
                                   "seq-1" 2
                                   (lambda (_sid idx _ep)
                                     (if (fx= idx 3)
                                       (make-u8vector 4096 255) ;; tampered payload!
                                       (vector-ref payloads idx))))))
                (check pst => 'digest-mismatch)
                (check pbytes => 0))
              (let ((snap-after (.call tc .snapshot)))
                (check (hash-ref snap-after "dram_only_bytes") => (hash-ref snap-before "dram_only_bytes"))
                (check (hash-ref snap-after "nvme_digest_rejects") => 1)
                (check (hash-ref snap-after "nvme_rollbacks") => 1)))
            ;; Clean selective `{sinks=0,1} U Top-2={3,5}` promotion succeeds through Ping-Pong streamer!
            (let-values (((pst picked pbytes)
                          (.call tc .promote-nvme-selective-to-dram!
                                 "seq-1" 2
                                 (lambda (_sid idx _ep) (vector-ref payloads idx)))))
              (check pst => 'promoted)
              (check picked => '(0 1 3 5))
              (check pbytes => 16384)
              (let ((snap-ok (.call tc .snapshot)))
                (check (<= (hash-ref snap-ok "total_dram_bytes")
                           (hash-ref snap-ok "floor_budget_bytes")) => #t))))
          (.call tc .close!)
          (.call arb .close!))))

    (test-case "RT-111/RT-117: Live bootstrap wires CompositionalFabric + TierCascade & disk-store floor gate"
      (reset-memory-governor!)
      (reset-kv-disk-store-stats!)
      (let ((binding (bootstrap-single-machine-residency!
                       (* 1024 1048576) 256 24 4 4096 #f)))
        (unwind-protect
          (begin
            (check (dram-compositional-fabric? (memory-governor-compositional-fabric)) => #t)
            (check (dram-tier-cascade-coordinator? (memory-governor-tier-cascade)) => #t)
            ;; RT-117: Floor pressure gate wired onto kv-disk-store!
            (kv-disk-set-floor-pressure-fn! (lambda () 3))
            (check (hash-ref (kv-disk-store-metrics) "floor_pressure_skips") => 0)
            (kv-disk-set-floor-pressure-fn! #f))
          (shutdown-single-machine-residency! binding)
          (check (memory-governor-compositional-fabric) => #f)
          (check (memory-governor-tier-cascade) => #f))))))
