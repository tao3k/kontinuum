;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-based verification for the six converged runtime Yuanxu Features:
;;;   1. `(decode +elastic-wavefront-moe)`
;;;   2. `(decode +spine-migration)`
;;;   3. `(emmu-kv +mesh-emmu-feedback)`
;;;   4. `(emmu-kv +packstore-integrity-guard)`
;;;   5. `(emmu-kv +emmu-scope-runtime)`
;;;   6. `(emmu-kv +epistemic-mmu)`

(import :std/test
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/types
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/moe
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/objects
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        :tao3k/kontinuum/runtime/wavefront/features/spine-migration/types
        :tao3k/kontinuum/runtime/wavefront/features/spine-migration/migration
        :tao3k/kontinuum/runtime/wavefront/features/spine-migration/objects
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/spine-migration/interface smig.)
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-feedback/types
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-feedback/feedback
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-feedback/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-feedback/interface mef.)
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-integrity-guard/types
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-integrity-guard/guard
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-integrity-guard/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/packstore-integrity-guard/interface pig.)
        :tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/types
        :tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/interface esr.)
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/types
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/arena
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/frame
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/policy
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/interface emmu.))

(export emmu-kv-feedback-packstore-scope-and-mmu-features-pbt-test)

(def (%make-sealed-manifest guard-iface gen live retr)
  (let ((doc (make-hash-table)))
    (hash-put! doc "format" "kontinuum-packstore-manifest-v1")
    (hash-put! doc "cache_engine" "emmu-cache")
    (hash-put! doc "emmu_cache_native_only" 1)
    (hash-put! doc "pack_generation" gen)
    (hash-put! doc "live_entries" live)
    (hash-put! doc "retracted_entries" retr)
    (hash-put! doc "sessions" '())
    (let ((seal (PackstoreIntegrityGuardIface-seal-digest guard-iface doc)))
      (hash-put! doc "manifest_sha256_hex" seal)
      doc)))

(def emmu-kv-feedback-packstore-scope-and-mmu-features-pbt-test
  (test-suite "emmu-kv-feedback-packstore-scope-and-mmu-features-pbt-test"
    (test-case "decode +elastic-wavefront-moe feature contract and cosine similarity invariants"
      (check (equal? (.@ ewm.Feature requires)
                     '(wavefront/expert-planner wavefront/wavefront-runtime wavefront/spine-lda-wavefront)) => #t)
      (check (eq? (.@ DecodeElasticWavefrontMoeExports feature) 'decode-elastic-wavefront-moe) => #t)
      (let* ((iface (.@ DecodeElasticWavefrontMoeExports elastic-wavefront-moe-iface))
             (a (f32vector 1.0 2.0 3.0 4.0))
             (b (f32vector 2.0 4.0 6.0 8.0))
             (o (f32vector -2.0 1.0 -4.0 3.0)))
        (check (ElasticWavefrontMoeIface? iface) => #t)
        (check (ElasticWavefrontMoeIface-cosine-sim-milli iface a b) => 1000)
        (check (ElasticWavefrontMoeIface-cosine-sim-milli iface a o) => 0)))

    (test-case "decode +spine-migration feature contract and migrator construction"
      (check (equal? (.@ smig.Feature requires) '(wavefront/spine-lda-wavefront)) => #t)
      (check (eq? (.@ DecodeSpineMigrationExports feature) 'decode-spine-migration) => #t)
      (let* ((iface (.@ DecodeSpineMigrationExports spine-migration-iface))
             (init-sp (vector (vector 0 1) (vector 2 3)))
             (mig (SpineMigrationIface-make-migrator iface #f 2 2 init-sp 2 2)))
        (check (SpineMigrationIface? iface) => #t)
        (check (.@ mig engine-id) => 'ascent-spine-migrator)
        (check (.@ mig n-layers) => 2)
        (check (.@ mig slots-per-layer) => 2)))

    (test-case "emmu-kv +mesh-emmu-feedback feature contract and telemetry lifecycle"
      (check (equal? (.@ mef.Feature requires) '(emmu-kv/spectral-basis emmu-kv/mesh-emmu-cache)) => #t)
      (check (eq? (.@ EmmuKvMeshEmmuFeedbackExports feature) 'emmu-kv-mesh-emmu-feedback) => #t)
      (let* ((iface (.@ EmmuKvMeshEmmuFeedbackExports mesh-emmu-feedback-iface))
             (fb (MeshEmmuFeedbackIface-open-feedback! iface))
             (al (MeshEmmuFeedbackIface-telemetry-alist iface fb)))
        (check (MeshEmmuFeedbackIface? iface) => #t)
        (check (cdr (assq 'emmu-absorbs al)) => 0)
        (check (cdr (assq 'emmu-reject-rollbacks al)) => 0)
        (check (cdr (assq 'emmu-s32-prune-calls al)) => 0)
        (MeshEmmuFeedbackIface-close-feedback! iface fb)
        (check #t => #t)))

    (test-case "emmu-kv +packstore-integrity-guard sealing, tamper rejection and generation guard"
      (check (equal? (.@ pig.Feature requires) '()) => #t)
      (check (eq? (.@ EmmuKvPackstoreIntegrityGuardExports feature) 'emmu-kv-packstore-integrity-guard) => #t)
      (let* ((iface (.@ EmmuKvPackstoreIntegrityGuardExports packstore-integrity-guard-iface))
             (doc (%make-sealed-manifest iface 7 4 0))
             (live-stats '((generation . 7) (live-entries . 4)))
             (stale-stats '((generation . 8) (live-entries . 4))))
        (check (PackstoreIntegrityGuardIface? iface) => #t)
        (check (u8vector? (PackstoreIntegrityGuardIface-canonical-bytes iface doc)) => #t)
        (check (= (string-length (PackstoreIntegrityGuardIface-seal-digest iface doc)) 64) => #t)
        (check (PackstoreIntegrityGuardIface-parse-strict iface "{broken") => #f)
        (check (hash-table? (PackstoreIntegrityGuardIface-parse-strict iface "{\"ok\":1}")) => #t)
        (let ((ok-res (PackstoreIntegrityGuardIface-verify-doc iface doc live-stats)))
          (check (cdr (assq 'ok ok-res)) => #t)
          (check (cdr (assq 'status ok-res)) => 200))
        (let ((gen-res (PackstoreIntegrityGuardIface-verify-doc iface doc stale-stats)))
          (check (cdr (assq 'ok gen-res)) => #f)
          (check (cdr (assq 'error gen-res)) => "pack_generation_mismatch"))
        (hash-put! doc "live_entries" 99)
        (let ((tamper-res (PackstoreIntegrityGuardIface-verify-doc iface doc live-stats)))
          (check (cdr (assq 'ok tamper-res)) => #f)
          (check (cdr (assq 'error tamper-res)) => "manifest_tamper_detected"))))

    (test-case "emmu-kv +emmu-scope-runtime pure-Scheme CoW scope and PackStore roundtrip"
      (check (equal? (.@ esr.Feature requires) '()) => #t)
      (check (eq? (.@ EmmuKvEmmuScopeRuntimeExports feature) 'emmu-kv-emmu-scope-runtime) => #t)
      (let* ((iface (.@ EmmuKvEmmuScopeRuntimeExports emmu-scope-runtime-iface))
             (rt (EmmuScopeRuntimeIface-open-rt iface "test.gguf" "test.head"))
             (sc (EmmuScopeRuntimeIface-open-scope iface rt 0 101))
             (pack (EmmuScopeRuntimeIface-open-packstore iface "/tmp/kont-pbt-esr.kpack"))
             (spine (make-u8vector 16 7))
             (toks  (s32vector 11 22 33 44))
             (ghost (make-u8vector 16 3)))
        (check (EmmuScopeRuntimeIface? iface) => #t)
        (EmmuScopeRuntimeIface-publish-scope! iface sc spine toks ghost)
        (check (EmmuScopeRuntimeIface-scope-len iface sc) => 4)
        (check (u8vector-length (EmmuScopeRuntimeIface-scope-h-spine iface sc)) => 32)
        (let ((child (EmmuScopeRuntimeIface-fork-scope iface sc 1)))
          (check (EmmuScopeRuntimeIface-scope-len iface child) => 4)
          (check (equal? (EmmuScopeRuntimeIface-scope-h-spine iface child)
                         (EmmuScopeRuntimeIface-scope-h-spine iface sc)) => #t)
          (EmmuScopeRuntimeIface-close-scope! iface child))
        (EmmuScopeRuntimeIface-park-pack! iface sc pack)
        (let ((ok-recall (EmmuScopeRuntimeIface-recall-pack! iface sc pack 101))
              (bad-recall (EmmuScopeRuntimeIface-recall-pack! iface sc pack 202)))
          (check (pair? ok-recall) => #t)
          (check bad-recall => #f))
        (EmmuScopeRuntimeIface-retract-compact! iface sc pack 101)
        (EmmuScopeRuntimeIface-close-packstore! iface pack)
        (EmmuScopeRuntimeIface-close-scope! iface sc)
        (EmmuScopeRuntimeIface-close-rt! iface rt)))

    (test-case "emmu-kv +epistemic-mmu arena, super32 frame codec and POO policy resolution"
      (check (equal? (.@ emmu.Feature requires) '()) => #t)
      (check (eq? (.@ EmmuKvEpistemicMmuExports feature) 'emmu-kv-epistemic-mmu) => #t)
      (let* ((iface (.@ EmmuKvEpistemicMmuExports epistemic-mmu-iface))
             (arena (EpistemicMmuIface-arena-create iface 8))
             (dom   (EpistemicMmuIface-domain-from-kv-scope iface "tenant:alpha:session"))
             (hsp   (make-u8vector 32 5))
             (hdr   (make-u8vector 32 9))
             (frm   (make-emmu-interop-frame hsp hdr 1 '((0 . 16) (16 . 32)) 250 dom))
             (sexp  (EpistemicMmuIface-frame->sexp iface frm))
             (back  (EpistemicMmuIface-sexp->frame iface sexp))
             (s32   (EpistemicMmuIface-super32-create iface 8 64))
             (hybrid-prof (.o ssm-slot-bytes: 4096))
             (mla-prof    (.o state-kind: 'mla-latent))
             (swa-prof    (.o sliding-window: 4096 global-every: 6)))
        (check (EpistemicMmuIface? iface) => #t)
        (check (EpistemicMmuIface-arena-planes-disjoint? iface arena) => #t)
        (check (> dom 0) => #t)
        (check (> (EpistemicMmuIface-crc32c iface hsp) 0) => #t)
        (check (>= (EpistemicMmuIface-shadow-price iface 128 250 4096 1.5) 0.0) => #t)
        (check (EpistemicMmuIface-frame-valid? iface frm) => #t)
        (check (EpistemicMmuIface-frame-valid? iface back) => #t)
        (check (equal? (emmu-interop-frame-def-use-spans back) '((0 . 16) (16 . 32))) => #t)
        (check (eq? (EpistemicMmuIface-resolve-policy-proto iface hybrid-prof)
                    EmmuHybridGdnQsaPolicy.) => #t)
        (check (eq? (EpistemicMmuIface-resolve-policy-proto iface mla-prof)
                    EmmuMlaLatentPolicy.) => #t)
        (check (eq? (EpistemicMmuIface-resolve-policy-proto iface swa-prof)
                    EmmuSlidingGlobalKvPolicy.) => #t)
        (EpistemicMmuIface-super32-close! iface s32)
        (EpistemicMmuIface-arena-close! iface arena)))

    (test-case "zero server forwarding shims remain for all six extracted runtime features"
      (for-each
        (lambda (legacy-path)
          (check (file-exists? legacy-path) => #f))
        '("server/http-plane/features/cluster-gateway/elastic-wavefront-moe.ss"
          "server/http-plane/features/cluster-gateway/ascent-spine-migration.ss"
          "server/http-plane/features/cluster-gateway/mesh-emmu-feedback.ss"
          "server/http-plane/features/cluster-gateway/packstore-integrity-guard.ss"
          "server/actor-protocol/idwr-scheme-emmu-scope.ss"
          "server/actor-protocol/epistemic-mmu.ss"
          "server/actor-protocol/epistemic-mmu-frame.ss"
          "server/actor-protocol/epistemic-mmu-policy.ss")))))
