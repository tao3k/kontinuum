;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Contract Tests for Split-MoE Ontology-Surge Single-CB,
;;; Zero-Deferral LUMI Mid-Decode Blit, Session-Coherent Ontology Surge Lease
;;; Retention, and Wave-Union Cold Amortization.

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind
                 split-ind-plan-select-non-t1)
        (only-in :tao3k/kontinuum/runtime/wavefront/ontology-session-surge-lease
                 OntologySessionSurgeLease.))

(export split-surge-and-session-ontology-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def split-surge-and-session-ontology-pbt-test
  (test-suite "split-surge-and-session-ontology-pbt"

    (test-case "POO composition inherits Shannon source-channel and adaptive elastic contracts"
      (check (object? ewm.SessionOntologySurgePolicy.) => #t)
      (check (object? OntologySessionSurgeLease.) => #t)
      (check (.@ ewm.SessionOntologySurgePolicy. zero-hardcoded-ram-floor?) => #t)
      (check (.@ ewm.SessionOntologySurgePolicy. zero-lumi-decode-deferral?) => #t)
      (check (.@ ewm.SessionOntologySurgePolicy. zero-redundant-same-turn-load?) => #t)
      (check (.@ ewm.SessionOntologySurgePolicy. zero-zombie-pressure-contract?) => #t)
      (check (.@ ewm.SessionOntologySurgePolicy. split-surge-min-targeted-pct) => 15)
      (check (.@ OntologySessionSurgeLease. zero-mmap-expert-invariant?) => #t)
      (check (procedure? (.@ OntologySessionSurgeLease. assert-shannon-source-channel-contract!)) => #t))

    (test-case "Split-MoE Ontology-Surge Single-CB unlocks 25.8% targeted Surge while failing closed on safety"
      ;; Exact 35B witness: E=256, K=8, Base=13 + Surge=53 = 66 (25.8% >= 15%)
      (check (ewm.sso-split-surge-single-cb-admissible?
               #f #t #t #t #t #t #t #t #t 1 8 0 0 53 66 256 8)
             => #t)
      ;; B=4 MTP linear speculative verification with gdn-ro=1
      (check (ewm.sso-split-surge-single-cb-admissible?
               #f #t #t #t #t #t #t #t #f 4 8 1 0 53 66 256 8)
             => #t)
      ;; Fail-closed checks: closed, zero surge, ungated recurrent, cooldown > 0, B > 8, < 15%
      (check (ewm.sso-split-surge-single-cb-admissible?
               #t #t #t #t #t #t #t #t #t 1 8 0 0 53 66 256 8)
             => #f)
      (check (ewm.sso-split-surge-single-cb-admissible?
               #f #t #t #t #t #t #t #t #t 1 8 0 0 0 66 256 8)
             => #f)
      (check (ewm.sso-split-surge-single-cb-admissible?
               #f #t #t #t #t #t #t #f #t 1 8 0 0 53 66 256 8)
             => #f)
      (check (ewm.sso-split-surge-single-cb-admissible?
               #f #t #t #t #t #t #t #t #t 1 8 0 1 53 66 256 8)
             => #f)
      (check (ewm.sso-split-surge-single-cb-admissible?
               #f #t #t #t #t #t #t #t #t 9 16 1 0 53 66 256 8)
             => #f)
      ;; Moderate-RAM 35B witness (13 Base + 23 Surge = 36 / 256 = 4.5x K >= 2K) admits cleanly!
      (check (ewm.sso-split-surge-single-cb-admissible?
               #f #t #t #t #t #t #t #t #t 1 8 0 0 23 36 256 8)
             => #t)
      ;; Sub-K surge (< top-k) and sub-15% stays denied
      (check (ewm.sso-split-surge-single-cb-admissible?
               #f #t #t #t #t #t #t #t #t 1 8 0 0 4 15 256 8)
             => #f))

    (test-case "LUMI fixed-buffer slab never defers mid-decode eviction while preserving legacy mmap deferral"
      (check (ewm.sso-lumi-mid-decode-defer-evict? #t #t #f) => #f)
      (check (ewm.sso-lumi-mid-decode-defer-evict? #t #t #t) => #f)
      (check (ewm.sso-lumi-mid-decode-defer-evict? #t #f #f) => #f)
      (check (ewm.sso-lumi-mid-decode-defer-evict? #f #t #f) => #t)
      (check (ewm.sso-lumi-mid-decode-defer-evict? #f #t #t) => #f)
      (check (ewm.sso-lumi-mid-decode-defer-evict? #f #f #f) => #f))

    (test-case "Machine-adaptive lease TTL and session-coherent Surge state machine properties"
      ;; Calm MacBook 32 GiB with 12 GiB free -> 56s; tight 8 GiB with 512 MiB free -> 9s
      (check (ewm.sso-adaptive-lease-ttl-sec 12288 32768 0 0) => 56)
      (check (ewm.sso-adaptive-lease-ttl-sec 512 8192 0 0) => 9)
      (check (ewm.sso-adaptive-lease-ttl-sec 32768 32768 0 0) => 120)
      (check (ewm.sso-adaptive-lease-ttl-sec 0 32768 0 0) => 5)
      ;; Any OS pressure or swapout forces TTL = 0 and immediate contraction
      (check (ewm.sso-adaptive-lease-ttl-sec 12288 32768 1 0) => 0)
      (check (ewm.sso-adaptive-lease-ttl-sec 12288 32768 0 1) => 0)
      ;; Randomized 2,000-trial property audit
      (let ((s 9001))
        (do ((i 0 (fx+ i 1))) ((fx>= i 2000))
          (set! s (%lcg s))
          (let* ((tr  (fx+ 4096 (fx* 1024 (fxmodulo s 64))))
                 (_   (set! s (%lcg s)))
                 (av  (fxmodulo s (fx+ tr 1)))
                 (_   (set! s (%lcg s)))
                 (prs (if (fx= (fxmodulo s 4) 0) (fx+ 1 (fxmodulo s 2)) 0))
                 (_   (set! s (%lcg s)))
                 (swp (if (fx= (fxmodulo s 5) 0) (fx+ 1 (fxmodulo s 3)) 0))
                 (_   (set! s (%lcg s)))
                 (idl (fxmodulo s 200))
                 (_   (set! s (%lcg s)))
                 (ev  (fxmodulo s 5))
                 (sc? (fx= (fxand s 1) 1))
                 (sa? (fx= (fxand s 2) 2))
                 (hl? (fx= (fxand s 4) 4))
                 (ttl (ewm.sso-adaptive-lease-ttl-sec av tr prs swp))
                 (act (ewm.sso-session-surge-lease-action ev sc? prs swp idl ttl sa? hl?)))
            (if (or (fx> prs 0) (fx> swp 0))
              (begin
                (check ttl => 0)
                (check act => (if sa? 3 0)))
              (begin
                (check (and (fx>= ttl 5) (fx<= ttl 120)) => #t)
                (when (and sa? (or (fx= ev 3) (fx= ev 4))) (check act => 3))
                (when (and sa? (fx= ev 2) (fx> idl ttl)) (check act => 3))
                (when (and sa? (fx= ev 0) sc?) (check act => 1))
                (when (and sa? (fx= ev 0) (not sc?)) (check act => 3))))))))

    (test-case "Surge-aware split-ind-plan-select-non-t1 matches Tier1 U Surge U Tier2 residency"
      (let* ((E 16) (K 4) (B 1)
             (ids (u32vector 1 2 3 4))
             (ws  (f32vector 0.4 0.3 0.2 0.1))
             (e2s (make-s32vector E -1)))
        ;; Expert 1 in Tier-1, Expert 2 in Surge, Expert 3 in Tier-2, Expert 4 cold
        (s32vector-set! e2s 1 0)
        (let* ((t2-l (s32vector 0))
               (t2-e (s32vector 3))
               (sg-fn (lambda (l e) (if (and (fx= l 0) (fx= e 2)) 0 -1)))
               (miss-exact (split-ind-plan-select-non-t1
                             B K E 0 65536 65536 4 ids ws e2s t2-l t2-e 0 #f sg-fn))
               ;; Under BoundedKl floor 50% (32768), Tier1(0.4) + Surge(0.3) = 0.7 >= 0.5 -> 0 misses!
               (miss-bkl   (split-ind-plan-select-non-t1
                             B K E 0 32768 32768 2 ids ws e2s t2-l t2-e 0 #f sg-fn)))
          (check miss-exact => '(4))
          (check miss-bkl => '()))))

    (test-case "Wave-union cold NVMe amortization strictly reduces per-token I/O for B >= 2"
      (let ((k1 (ewm.sso-wave-union-cold-kib-per-tok 1 12 2048 #f))
            (k2 (ewm.sso-wave-union-cold-kib-per-tok 2 12 2048 #f))
            (k4 (ewm.sso-wave-union-cold-kib-per-tok 4 12 2048 #f)))
        (check k1 => 24576)
        (check k2 => 12288)
        (check k4 => 6144)
        (check (<= k4 k2) => #t)
        (check (<= k2 k1) => #t)
        (check (ewm.sso-wave-union-cold-kib-per-tok 4 12 2048 #t) => 0)))))
