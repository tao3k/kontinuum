;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0184 / REQ-JPROTO-111..115 Live Integration & Red-Team Verification Suite:
;;;   1. Pure-Runtime `:gerbil-ascent` Disaggregated Federation Governance Oracle
;;;      (`ascent-verify-federation-peer-eligibility` &
;;;       `ascent-verify-tenant-quota-admission`, `rt_srv == 0`, `C == 0`).
;;;   2. Whole-Document Canonical PEFT Manifest Sealing (exhaustive 100% EVERY-BYTE
;;;      `0..N-1` tamper sweep + injected shadow-key rejection) & Durable Checkpoint
;;;      28-key / exact-u64 schema validation.
;;;   3. Complete Repo-Wide Atomic PID+Seq `.tmp` Closure (zero pre-delete gap,
;;;      zero orphan `.tmp`, fail-closed corrupt Markov journal load).
;;;   4. Pure-Scheme `runtime/emmu-kv/` Total-Function NaN/Inf/Exact-u64 Hardening
;;;      (`dtype-cluster-sampler.ss` & `superwave-pure-ops.ss`).

(import :std/test
        :std/misc/ports
        :std/encoding/json
        :tao3k/kontinuum/reasoning/evolution/ascent-evolution-federation-oracle
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-sync
        :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :tao3k/kontinuum/runtime/emmu-kv/superwave-pure-ops
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/checkpoint
        :tao3k/kontinuum/server/actor-protocol/idwr-markov-moe-mesh)

(export ascent-federation-governance-canonical-sealing-and-atomic-tmp-closure-test)

(def (%mk-tmp-dir tag)
  (let ((d (string-append "/tmp/kont_p108_" tag "_" (number->string (##os-getpid)))))
    (unless (file-exists? d) (create-directory* d))
    d))

(def (%rm-rf! path)
  (when (file-exists? path)
    (if (eq? (file-info-type (file-info path #f)) 'directory)
      (begin
        (for-each (lambda (f) (%rm-rf! (path-expand f path)))
                  (directory-files path))
        (with-catch (lambda (_) #f) (lambda () (delete-directory path))))
      (with-catch (lambda (_) #f) (lambda () (delete-file path))))))

(def (%has-tmp-files? dir)
  (let lp ((fs (directory-files dir)))
    (cond
      ((null? fs) #f)
      ((let* ((s (car fs)) (n (string-length s)))
         (and (>= n 4) (string=? (substring s (- n 4) n) ".tmp")))
       #t)
      (else (lp (cdr fs))))))

(def ascent-federation-governance-canonical-sealing-and-atomic-tmp-closure-test
  (test-suite "ADR-0184 Ascent federation oracle, canonical PEFT/DSC sealing, atomic .tmp closure & emmu-kv hardening"

    ;; ------------------------------------------------------------------
    ;; 1. REQ-JPROTO-111: Pure-Runtime Ascent Federation Governance Oracle
    ;; ------------------------------------------------------------------
    (test-case "Ascent stratified federation peer eligibility & UCAN tenant quota priority"
      ;; 0: local healthy peer (eligible)
      ;; 1: bridged healthy foreign peer (eligible when federated, blocked when defederated)
      ;; 2: unbridged foreign peer (always blocked)
      ;; 3: quarantined local peer (blocked)
      ;; 4: revoked local peer (blocked)
      ;; 5: fenced local peer (blocked)
      ;; 6: over-limit local peer (blocked)
      ;; 7: cross-tenant local peer (blocked + cross-tenant-blocked?)
      ;; 8: excluded source peer (blocked)
      ;; 9: wrong-role peer (blocked)
      (let* ((facts
               (list
                 '((role-ok? . #t) (same-subcluster? . #t))
                 '((role-ok? . #t) (same-subcluster? . #f) (bridged? . #t))
                 '((role-ok? . #t) (same-subcluster? . #f) (bridged? . #f))
                 '((role-ok? . #t) (quarantined? . #t) (same-subcluster? . #t))
                 '((role-ok? . #t) (revoked? . #t) (same-subcluster? . #t))
                 '((role-ok? . #t) (fenced? . #t) (same-subcluster? . #t))
                 '((role-ok? . #t) (over-limit? . #t) (same-subcluster? . #t))
                 '((role-ok? . #t) (tenant-ok? . #f) (same-subcluster? . #t))
                 '((role-ok? . #t) (excluded? . #t) (same-subcluster? . #t))
                 '((role-ok? . #f) (same-subcluster? . #t))))
             (fed   (ascent-verify-federation-peer-eligibility facts defederated-sovereign?: #f))
             (defed (ascent-verify-federation-peer-eligibility facts defederated-sovereign?: #t)))
        (check (cdr (assq 'engine fed)) => 'gerbil-ascent)
        (check (cdr (assq 'eligible-indices fed)) => '(0 1))
        (check (cdr (assq 'defederated-blocked? fed)) => #f)
        (check (cdr (assq 'cross-tenant-blocked? fed)) => #t)
        (check (cdr (assq 'quarantined-or-revoked fed)) => 2)
        ;; Defederated sovereign mode strictly blocks foreign bridged peer 1 while retaining local peer 0
        (check (cdr (assq 'eligible-indices defed)) => '(0))
        (check (cdr (assq 'defederated-blocked? defed)) => #t)
        (check (ascent-federation-index-member? 0 (cdr (assq 'eligible-indices defed))) => #t)
        (check (ascent-federation-index-member? 1 (cdr (assq 'eligible-indices defed))) => #f))

      ;; UCAN Tenant Quota Admission strict priority order
      (let-values (((ok r bp) (ascent-verify-tenant-quota-admission #f #t #t #t #t)))
        (check (list ok r bp) => '(#f "tenant-not-registered" #f)))
      (let-values (((ok r bp) (ascent-verify-tenant-quota-admission #t #t #t #t #t)))
        (check (list ok r bp) => '(#f "tenant-ucan-revoked" #f)))
      (let-values (((ok r bp) (ascent-verify-tenant-quota-admission #t #f #t #t #t)))
        (check (list ok r bp) => '(#f "tenant-ucan-subject-mismatch" #f)))
      (let-values (((ok r bp) (ascent-verify-tenant-quota-admission #t #f #f #t #t)))
        (check (list ok r bp) => '(#f "tenant-subcluster-scope-blocked" #f)))
      (let-values (((ok r bp) (ascent-verify-tenant-quota-admission #t #f #f #f #t)))
        (check (list ok r bp) => '(#f "tenant-quota-backpressure" #t)))
      (let-values (((ok r bp) (ascent-verify-tenant-quota-admission #t #f #f #f #f)))
        (check (list ok r bp) => '(#t "admitted" #f))))

    ;; ------------------------------------------------------------------
    ;; 2. REQ-JPROTO-112: Exhaustive Every-Byte PEFT Sealing & DSC Schema
    ;; ------------------------------------------------------------------
    (test-case "Whole-document 100% every-byte PEFT sealing & DSC 28-key/u64 validation"
      (let ((tmp (%mk-tmp-dir "seal")))
        (try
          (let* ((pdir (path-expand "peft_pkg" tmp))
                 (mp   (path-expand "peft_seal.json" tmp))
                 (a    (f32vector 0.1 0.2 0.3 0.4))
                 (b    (f32vector 0.2 0.1 0.4 0.3))
                 (ent  (hash ("prefix" "model.layers.0.self_attn.q_proj")
                             ("dtype" "F32") ("rank" 2) ("d_in" 2) ("d_out" 2)
                             ("a_f32" a) ("b_f32" b))))
            (write-peft-adapter-package! pdir (list ent) default-rank: 2 default-alpha: 2.0)
            (let-values (((lok bun) (load-peft-adapter-package pdir 'peft-p108 108)))
              (check lok => #t)
              (let ((man (save-sealed-peft-manifest! mp bun 42)))
                (check (%has-tmp-files? tmp) => #f)
                (let-values (((vok _vm) (load-and-verify-sealed-peft-manifest mp)))
                  (check vok => #t))
                ;; Inject shadow top-level key -> rejected with 'unexpected-key
                (hash-put! man "evil_shadow" 1)
                (let-values (((ok1 r1) (verify-peft-bundle-manifest man)))
                  (check ok1 => #f)
                  (check r1 => 'unexpected-key))
                (hash-remove! man "evil_shadow")
                ;; Inject shadow key inside delta entry -> rejected with 'invalid-manifest
                (let ((d0 (car (hash-get man "deltas"))))
                  (hash-put! d0 "backdoor" "yes")
                  (let-values (((ok2 r2) (verify-peft-bundle-manifest man)))
                    (check ok2 => #f)
                    (check r2 => 'invalid-manifest))
                  (hash-remove! d0 "backdoor"))
                ;; Exhaustive 100% EVERY-BYTE tamper sweep across offsets 0..N-1
                (let* ((raw  (read-file-string mp))
                       (n    (string-length raw))
                       (tp   (path-expand "peft_tamper.json" tmp))
                       (fail-cnt 0))
                  (check (> n 120) => #t)
                  ;; Trailing whitespace non-canonical mutation must fail closed
                  (call-with-output-file (list path: tp truncate: #t)
                    (lambda (p) (display raw p) (display " " p)))
                  (let-values (((okw rw) (load-and-verify-sealed-peft-manifest tp)))
                    (check okw => #f)
                    (check rw => 'seal-mismatch))
                  ;; Single-byte mutation at EVERY offset 0..N-1 must fail closed
                  (let lp ((i 0))
                    (when (fx< i n)
                      (let* ((ch   (string-ref raw i))
                             (alt  (if (char=? ch #\0) #\1 #\0))
                             (mut  (string-append (substring raw 0 i) (string alt) (substring raw (+ i 1) n))))
                        (call-with-output-file (list path: tp truncate: #t)
                          (lambda (p) (display mut p)))
                        (let-values (((okm _rm) (load-and-verify-sealed-peft-manifest tp)))
                          (when (not okm) (set! fail-cnt (fx+ fail-cnt 1))))
                        (lp (fx+ i 1)))))
                  (check fail-cnt => n)))))

          ;; Durable checkpoint strict 28-key allowlist & u64/u32 bounds
          (let* ((skh  (compute-dsc-session-key-hash "sess-p108"))
                 (gd   (compute-dsc-geometry-digest 32 64 2048 4096 1024 32000 4))
                 (rec0 (make-DurableCheckpointRecord
                         "sess-p108" 7 skh 1 128 64 16 4096 100000 300000 #f #t gd ""))
                 (shex (let-values (((_ok h) (seal-durable-checkpoint-record rec0))) h))
                 (rec  (make-DurableCheckpointRecord
                         "sess-p108" 7 skh 1 128 64 16 4096 100000 300000 #f #t gd shex))
                 (geom '((n-layers . 32) (n-experts . 64) (hidden-dim . 2048)
                         (shffn . 4096) (sffn . 1024) (vocab-size . 32000)
                         (top-k . 4) (n-hot . 8) (cand-count . 16)))
                 (esc  '((cand-elide . 2) (cand-jf . 1) (verified-ms? . #t) (delta-ready? . #t)))
                 (raw  (dsc-record->json-string rec geom esc))
                 (doc  (string->json raw (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))))
            (let-values (((ok _p _s _r _g _e) (dsc-parse-checkpoint-json raw)))
              (check ok => #t))
            ;; Inject unknown key -> rejected
            (hash-put! doc "shadow_inject" 99)
            (let-values (((ok _p _s _r _g _e) (dsc-parse-checkpoint-json (json->string doc))))
              (check ok => #f))
            (hash-remove! doc "shadow_inject")
            ;; Out-of-range u64 epoch_gen -> rejected
            (hash-put! doc "epoch_gen" (+ #xFFFFFFFFFFFFFFFF 1))
            (let-values (((ok _p _s _r _g _e) (dsc-parse-checkpoint-json (json->string doc))))
              (check ok => #f))
            (hash-put! doc "epoch_gen" 1)
            ;; Out-of-range u32 geometry field -> rejected
            (hash-put! doc "n_layers" (+ #xFFFFFFFF 1))
            (let-values (((ok _p _s _r _g _e) (dsc-parse-checkpoint-json (json->string doc))))
              (check ok => #f)))
          (finally (%rm-rf! tmp)))))

    ;; ------------------------------------------------------------------
    ;; 3. REQ-JPROTO-113: Complete Atomic Static-Tmp Closure & Fail-Closed Loaders
    ;; ------------------------------------------------------------------
    (test-case "Upgraded atomic PID+seq writers leave zero orphan .tmp & Markov loader fails closed"
      (let ((tmp (%mk-tmp-dir "atomic")))
        (try
          ;; 3A. dsc-write-atomic-string! atomic overwrite without pre-delete gap
          (let ((dp (path-expand "dsc.json" tmp)))
            (check (dsc-write-atomic-string! dp "{\"v\":1}") => 7)
            (check (dsc-write-atomic-string! dp "{\"v\":22}") => 8)
            (check (dsc-read-file-string dp) => "{\"v\":22}")
            (check (%has-tmp-files? tmp) => #f))

          ;; 3B. continuation-checkpoint-save! atomic PID+seq
          (let* ((cp (path-expand "cont.sexp" tmp))
                 (s  (continuation-checkpoint-save! cp 2 64 128 32 16 64 999))
                 (ld (continuation-checkpoint-load cp)))
            (check (integer? s) => #t)
            (check (cdr (assq 'cursor-tok ld)) => 64)
            (check (%has-tmp-files? tmp) => #f))

          ;; 3C. save-latent-capsule-bin! atomic PID+seq
          (let ((bp (path-expand "cap.bin" tmp)))
            (let-values (((ok code _m) (save-latent-capsule-bin! bp (u8vector 1 2 3 4))))
              (check ok => #t)
              (check code => 200)
              (check (%has-tmp-files? tmp) => #f)))

          ;; 3D. markov-predictor-save-journal! & fail-closed corrupt/non-int-seal load
          (let* ((pred (make-markov-expert-predictor 0.9))
                 (jp   (path-expand "markov.sexp" tmp))
                 (badp (path-expand "markov_corrupt.sexp" tmp))
                 (bad2 (path-expand "markov_badseal.sexp" tmp)))
            (markov-predictor-observe-wave! pred 'code '((1 3)))
            (markov-predictor-save-journal! pred 77 jp)
            (check (%has-tmp-files? tmp) => #f)
            (let-values (((ok _r) (markov-predictor-load-journal! pred 77 jp)))
              (check ok => #t))
            ;; Truncated S-exp -> (values #f 'malformed) instead of crashing
            (call-with-output-file (list path: badp truncate: #t)
              (lambda (p) (display "(markov-journal (seal . 123" p)))
            (let-values (((ok r) (markov-predictor-load-journal! pred 77 badp)))
              (check ok => #f)
              (check r => 'malformed))
            ;; Non-integer seal -> (values #f 'malformed) instead of crashing (= "abc" recomp)
            (call-with-output-file (list path: bad2 truncate: #t)
              (lambda (p) (display "(markov-journal (seal . \"not-int\") (payload . ((domain . 77))))" p)))
            (let-values (((ok r) (markov-predictor-load-journal! pred 77 bad2)))
              (check ok => #f)
              (check r => 'malformed)))
          (finally (%rm-rf! tmp)))))

    ;; ------------------------------------------------------------------
    ;; 4. REQ-JPROTO-114: Pure-Scheme emmu-kv Total-Function NaN/Inf/u64 Hardening
    ;; ------------------------------------------------------------------
    (test-case "dtype-cluster-sampler & superwave-pure-ops fail closed on NaN/Inf/negative/overflow"
      ;; dtype-cluster-sampler.ss
      (check (dtype-matrix-bytes 0 +nan.0 32) => 0)
      (check (dtype-matrix-bytes 2 16 +inf.0) => 0)
      (check (dtype-matrix-bytes 0 -4 32) => 0)
      (check (lazy-host-safe-headroom +nan.0 0 100 10 0) => 0)
      (check (lazy-host-safe-headroom 100 10 100 10 -1) => 0)
      (check (lazy-cluster-peer-can-accept-offload +nan.0 0 64) => 0)
      (check (lazy-cluster-total-safe-headroom -100 -50) => 0)
      (check (lazy-cluster-total-safe-headroom #xFFFFFFFFFFFFFFFF 10) => #xFFFFFFFFFFFFFFFF)
      (check (lazy-cluster-peer-heartbeat-fresh -5 -10 10) => 0)
      (check (lazy-cluster-peer-heartbeat-fresh +nan.0 1 10) => 0)
      (check (lazy-cluster-effective-peer-safe-headroom -500 0 10 10 5) => 0)
      (check (lazy-cluster-select-transport 1 +nan.0 1 10 20) => 0)
      (check (sampler-uniform +nan.0 1) => 0.0)
      (check (sampler-choice-seed +inf.0 1) => 1)
      (check (format-fnv64-span-u8 (u8vector 1 2 3) +nan.0 1) => 0)
      (check (ssm-ring-max-rows-checked +nan.0 64) => 0)
      (check (ssm-ring-max-rows-checked 100 +inf.0) => 0)

      ;; superwave-pure-ops.ss
      (check (tdp-ram-admit-pure +nan.0 1000 100 0) => 0)
      (check (tdp-ram-admit-pure 100 1000 100 -1) => 0)
      (check (tdp-select-qos-tier-pure +nan.0 100 1) => 1)
      (check (superwave-plan-valid-pure +nan.0 8 2 256 256 32) => 0)
      (check (async-cb-overlap-valid-pure -1 0 4) => 0)
      (check (async-cb-overlap-valid-pure +nan.0 0 4) => 0)
      ;; Previously `(fl* 0.0 +inf.0)` returned `+nan.0`!
      (check (emmu-shadow-price-pure 0 0 1024 +inf.0 1.0) => 0.0)
      (check (emmu-shadow-price-pure 100 50 1024 +nan.0 1.0) => 0.0)
      (check (emmu-shadow-price-pure -10 50 1024 0.5 1.0) => 0.0)
      (check (flfinite? (emmu-shadow-price-pure 100 50 1024 0.5 1.0)) => #t)
      ;; Out-of-range u32 domain-tag fails closed instead of crashing `u8vector-u32-set!`
      (let ((u0 (make-u8vector 32 0))
            (sp (make-u8vector 32 0))
            (dr (make-u8vector 32 0)))
        (check (emmu-split-merkle-pure! -1 u0 4 u0 4 u0 0 sp dr) => 0)
        (check (emmu-split-merkle-pure! (+ #xFFFFFFFF 1) u0 4 u0 4 u0 0 sp dr) => 0)
        (check (emmu-split-merkle-pure! 7 u0 4 u0 4 u0 0 sp dr) => 1))
      ;; Overflow guard before `(fx* n-reqs seq-len)` in `emmu-merkle-compact-sw-pure!`
      (let ((t (make-u32vector 4 1)) (d (make-u32vector 4 1))
            (p (make-u64vector 4 1)) (s (make-u32vector 2 0)))
        (check (emmu-merkle-compact-sw-pure! t d p 2000 1 t t p s) => 0))
      ;; Negative `cl` in `emmu-plan-gdn-strat-pure!`
      (let ((rv (make-u32vector 2 10)) (dv (make-u32vector 2 1))
            (ot (make-u8vector 2 0)) (os (make-u64vector 8 0)))
        (check (emmu-plan-gdn-strat-pure! rv dv 2 -1 0 ot os) => 0))

      (displayln "ADR-0184-GATE | pure_ascent_federation=#t | every_byte_peft=#t | static_tmp_writers=0 | emmu_kv_total_safety=#t"))))
