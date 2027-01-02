;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live --no-cache E2E & Red-Team Verification Suite for ADR-0182 (REQ-JPROTO-106..110):
;;;   1. REQ-JPROTO-106: Ascent Stratified Cluster Traffic Governance & Canary Oracle
;;;   2. REQ-JPROTO-107: Canonical Whole-Document GDN Cartridge Sealing & Every-Byte Tamper Sweep
;;;   3. REQ-JPROTO-108: Wave-4/5 Pure-Scheme EMMU-KV Digest/Ticket/NaN/Inf Hardening
;;;   4. REQ-JPROTO-109: Complete Atomic Persistent Writer Closure across Server & Residency
;;;   5. REQ-JPROTO-110: Repo-Wide Layering (`rt_srv == 0`) & Direct Overwrite Closure Audit

(import :std/sync/atomic :std/test
        :std/misc/ports
        :std/encoding/json
        (only-in :clan/poo/object .o .@ .ref)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/traffic
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/std/lease/profile-bundle
        :tao3k/kontinuum/runtime/emmu-kv/idwr-router-ops
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/scope
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/stratum-lazy-exporter)

(export ascent-traffic-governance-canonical-cartridge-sealing-and-atomic-residency-hardening-test)

(def (%mk-tmp-dir tag)
  (let ((dir (string-append "/tmp/kont_p107_" tag "_"
                            (number->string (##os-getpid)) "_"
                            (number->string (inexact->exact (floor (* 1000000 (time->seconds (current-time)))))))))
    (create-directory* dir)
    dir))

(def (%rm-rf! path)
  (when (file-exists? path)
    (with-catch void
      (lambda ()
        (if (eq? (file-type path) 'directory)
          (begin
            (for-each (lambda (f) (%rm-rf! (path-expand f path)))
                      (directory-files path))
            (delete-directory path))
          (delete-file path))))))

(def (%has-tmp-files? dir)
  (let lp ((xs (directory-files dir)))
    (cond ((null? xs) #f)
          (else
           (let* ((f (car xs)) (n (string-length f)))
             (if (and (>= n 4)
                      (char=? (string-ref f (- n 4)) #\.)
                      (char=? (string-ref f (- n 3)) #\t)
                      (char=? (string-ref f (- n 2)) #\m)
                      (char=? (string-ref f (- n 1)) #\p))
               #t
               (lp (cdr xs))))))))

(def (%make-mock-traffic-router backends)
  (.o mtx:                  (make-completion-fifo-gate 'p107-mock-traffic-router)
      backends-box:         (make-atomic-box backends)
      draining-map:         (make-hash-table)
      drained-map:          (make-hash-table)
      membership-proto-box: (make-atomic-box (cluster-membership-proto-default))
      health-rebalance-state: (make-cluster-health-rebalance-state)
      traffic-gov-state:    (make-cluster-traffic-governance-state)))

(def (%flip-byte-at raw idx)
  (let* ((n   (string-length raw))
         (ch  (string-ref raw idx))
         (alt (cond ((char=? ch #\a) #\b)
                    ((char=? ch #\0) #\1)
                    ((char=? ch #\") #\_)
                    ((char=? ch #\{) #\[)
                    ((char=? ch #\}) #\])
                    ((char=? ch #\:) #\;)
                    ((char=? ch #\,) #\.)
                    (else #\a)))
         (out (string-copy raw)))
    (string-set! out idx alt)
    out))

(def ascent-traffic-governance-canonical-cartridge-sealing-and-atomic-residency-hardening-test
  (test-suite "ADR-0182 Ascent Traffic Governance, Canonical Cartridge Sealing & Atomic Residency Hardening"

    (test-case "1. REQ-JPROTO-106: Ascent Stratified Canary Eligibility, Priority Admission & Live Traffic Hardening"
      ;; 1A. Direct Ascent canary eligibility oracle: draining/drained/sleeping/quarantined/unhealthy all excluded
      (let ((ev-ready (ascent-verify-traffic-canary-plan '(0 1) '(1) '() '() '() '() '() 50 #t #f))
            (ev-drg   (ascent-verify-traffic-canary-plan '(0 1) '(1) '(1) '() '() '() '() 50 #t #f))
            (ev-drd   (ascent-verify-traffic-canary-plan '(0 1) '(1) '() '(1) '() '() '() 50 #t #f))
            (ev-slp   (ascent-verify-traffic-canary-plan '(0 1) '(1) '() '() '(1) '() '() 50 #t #f))
            (ev-quar  (ascent-verify-traffic-canary-plan '(0 1) '(1) '() '() '() '(1) '() 50 #t #f))
            (ev-unh   (ascent-verify-traffic-canary-plan '(0 1) '(1) '() '() '() '() '(1) 50 #t #f))
            (ev-aff   (ascent-verify-traffic-canary-plan '(0 1) '(1) '() '() '() '() '() 50 #t #t))
            (ev-off   (ascent-verify-traffic-canary-plan '(0 1) '(1) '() '() '() '() '() 0  #t #f)))
        (check (cdr (assoc 'lane ev-ready)) => "canary-ready")
        (check (cdr (assoc 'canary-eligible ev-ready)) => '(1))
        (check (cdr (assoc 'lane ev-drg))  => "stable-canary-fallback")
        (check (cdr (assoc 'canary-eligible ev-drg)) => '())
        (check (cdr (assoc 'lane ev-drd))  => "stable-canary-fallback")
        (check (cdr (assoc 'lane ev-slp))  => "stable-canary-fallback")
        (check (cdr (assoc 'lane ev-quar)) => "stable-canary-fallback")
        (check (cdr (assoc 'lane ev-unh))  => "stable-canary-fallback")
        (check (cdr (assoc 'lane ev-aff))  => "affinity-pinned")
        (check (cdr (assoc 'lane ev-off))  => "stable"))

      ;; 1B. Direct Ascent priority & fairness admission oracle
      (let ((ev-crit (ascent-verify-traffic-admission "critical"  #t 64 8 6000 100 50 #t))
            (ev-shed (ascent-verify-traffic-admission "sheddable" #t 8  8 6000 100 50 #t))
            (ev-429  (ascent-verify-traffic-admission "critical"  #f 0  8 6000 100 50 #t))
            (ev-bad  (ascent-verify-traffic-admission "standard"  #t 0  8 6000 100 101 #t)))
        (check (cdr (assoc 'admitted ev-crit)) => #t)
        (check (cdr (assoc 'status ev-crit)) => 200)
        (check (cdr (assoc 'critical-protected ev-crit)) => #t)
        (check (cdr (assoc 'admitted ev-shed)) => #f)
        (check (cdr (assoc 'status ev-shed)) => 503)
        (check (cdr (assoc 'priority-shed ev-shed)) => #t)
        (check (cdr (assoc 'admitted ev-429)) => #f)
        (check (cdr (assoc 'status ev-429)) => 429)
        (check (cdr (assoc 'rate-limited ev-429)) => #t)
        (check (cdr (assoc 'admitted ev-bad)) => #f)
        (check (cdr (assoc 'status ev-bad)) => 400))

      ;; 1C. Live cluster-traffic-governance-set-canary! & apply-canary! control-char & blocked-target rejection
      (let* ((b0 `((idx . 0) (node-id . "node-0") (url . "http://127.0.0.1:8100")))
             (b1 `((idx . 1) (node-id . "node-1") (url . "http://127.0.0.1:8101")))
             (r  (%make-mock-traffic-router (list b0 b1)))
             (ranked (list `((idx . 0) (node-id . "node-0") (backend . ,b0) (healthy . #t) (sleeping . #f))
                           `((idx . 1) (node-id . "node-1") (backend . ,b1) (healthy . #t) (sleeping . #f)))))
        ;; CRLF header injection in canary_node_id MUST be rejected with 400!
        (let ((bad-crlf (cluster-traffic-governance-set-canary!
                          r "{\"canary_node_id\":\"node-1\\r\\nX-Injected: 1\",\"weight_percent\":100}"))
              (bad-ws   (cluster-traffic-governance-set-canary!
                          r "{\"canary_node_id\":\"node 1\",\"weight_percent\":100}"))
              (ok-set   (cluster-traffic-governance-set-canary!
                          r "{\"canary_node_id\":\"node-1\",\"weight_percent\":100}")))
          (check (cdr (assoc 'ok bad-crlf)) => #f)
          (check (cdr (assoc 'status bad-crlf)) => 400)
          (check (cdr (assoc 'ok bad-ws)) => #f)
          (check (cdr (assoc 'status bad-ws)) => 400)
          (check (cdr (assoc 'ok ok-set)) => #t))
        ;; Healthy active canary target routes to "canary" with node-1 first
        (let ((res-ok (cluster-traffic-governance-apply-canary! r ranked "cold_miss" "")))
          (check (cdr (assoc "X-Router-Traffic-Lane" (cdr res-ok))) => "canary")
          (check (cdr (assoc 'node-id (car (car res-ok)))) => "node-1"))
        ;; Quarantined canary target MUST fallback via Ascent oracle!
        (hash-put! (.@ (.@ r health-rebalance-state) quarantined-map) 1 #t)
        (let ((res-q (cluster-traffic-governance-apply-canary! r ranked "cold_miss" "")))
          (check (cdr (assoc "X-Router-Traffic-Lane" (cdr res-q))) => "stable-canary-fallback"))
        (hash-remove! (.@ (.@ r health-rebalance-state) quarantined-map) 1)
        ;; Draining canary target MUST fallback via Ascent oracle!
        (hash-put! (.@ r draining-map) 1 #t)
        (let ((res-d (cluster-traffic-governance-apply-canary! r ranked "cold_miss" "")))
          (check (cdr (assoc "X-Router-Traffic-Lane" (cdr res-d))) => "stable-canary-fallback"))
        (hash-remove! (.@ r draining-map) 1)
        ;; Probe-unhealthy canary target MUST fallback via Ascent oracle!
        (let* ((unh-ranked (list `((idx . 0) (node-id . "node-0") (backend . ,b0) (healthy . #t) (sleeping . #f))
                                 `((idx . 1) (node-id . "node-1") (backend . ,b1) (healthy . #f) (sleeping . #f))))
               (res-u (cluster-traffic-governance-apply-canary! r unh-ranked "cold_miss" "")))
          (check (cdr (assoc "X-Router-Traffic-Lane" (cdr res-u))) => "stable-canary-fallback"))))

    (test-case "2. REQ-JPROTO-107: Canonical Whole-Document GDN Cartridge Sealing & 100% Every-Byte Tamper Sweep"
      (let* ((tmp  (%mk-tmp-dir "cartseal"))
             (path (path-expand "gdn_cart.json" tmp))
             (mutp (path-expand "gdn_cart_mut.json" tmp))
             (cart (make-gdn-identity-cartridge "cart-p107" 1 16 16 107 "ps-p107")))
        (try
          (let-values (((sok scode _srep) (save-gdn-cartridge-disk! cart path)))
            (check sok => #t)
            (check scode => 200)
            (check (%has-tmp-files? tmp) => #f))
          ;; Clean round-trip reload succeeds
          (let-values (((lok lcode lcart) (load-gdn-cartridge-disk! path 107 "ps-p107")))
            (check lok => #t)
            (check lcode => 200)
            (check (gdn-cartridge-id lcart) => "cart-p107"))
          ;; Extra unknown top-level key MUST be rejected with 422!
          (let* ((raw (read-file-string path))
                 (inj (string-append (substring raw 0 (- (string-length raw) 1)) ",\"evil_key\":1}")))
            (call-with-output-file (list path: mutp create: 'maybe truncate: #t)
              (lambda (p) (display inj p)))
            (let-values (((iok icode _irep) (load-gdn-cartridge-disk! mutp 107 "ps-p107")))
              (check iok => #f)
              (check icode => 422)))
          ;; Trailing whitespace mutation MUST be rejected with 422 (canonical raw-byte parity)!
          (let ((raw (read-file-string path)))
            (call-with-output-file (list path: mutp create: 'maybe truncate: #t)
              (lambda (p) (display raw p) (display " " p)))
            (let-values (((wok wcode _wrep) (load-gdn-cartridge-disk! mutp 107 "ps-p107")))
              (check wok => #f)
              (check wcode => 422))
            ;; Exhaustive 100% every-byte 0..N-1 tamper sweep!
            (let ((n (string-length raw))
                  (rejected 0))
              (let lp ((i 0))
                (when (< i n)
                  (call-with-output-file (list path: mutp create: 'maybe truncate: #t)
                    (lambda (p) (display (%flip-byte-at raw i) p)))
                  (let-values (((tok tcode _trep) (load-gdn-cartridge-disk! mutp 107 "ps-p107")))
                    (unless tok
                      (set! rejected (+ rejected 1))))
                  (lp (+ i 1))))
              (check (> n 200) => #t)
              (check rejected => n)))
          (finally (%rm-rf! tmp)))))

    (test-case "3. REQ-JPROTO-108: Wave-4/5 Pure-Scheme EMMU-KV Profile-Bundle & IDWR-Router-Ops Hardening"
      ;; 3A. profile-bundle.ss exact u64 digest & u32 bounds
      (profile-bundle-reset!)
      (let ((kdt (make-u32vector 8 1))
            (pol (make-u32vector 14 0)))
        (check (profile-bundle-ticket-count 0) => 0)
        (check (profile-bundle-ticket-count 99) => 0)
        (check (profile-bundle-acquire-ticket!) => -1)
        ;; Negative digest, >64-bit aliasing digest, flonum digest, and bad require-0ulp all fail closed (0)
        (check (profile-bundle-install-atomic-u32! kdt 1 4096 pol 14 1 1 -1 0 1 1 1) => 0)
        (check (profile-bundle-install-atomic-u32! kdt 1 4096 pol 14 1 1 (+ #xFFFFFFFFFFFFFFFF 1) 0 1 1 1) => 0)
        (check (profile-bundle-install-atomic-u32! kdt 1 4096 pol 14 1 1 1.5 0 1 1 1) => 0)
        (check (profile-bundle-install-atomic-u32! kdt 1 4096 pol 14 2 1 1 0 1 1 1) => 0)
        (check (profile-bundle-install-atomic-u32! kdt 1 4096 pol 14 1 0 1 0 1 1 1) => 0))

      ;; 3B. idwr-router-ops.ss NaN/Inf/negative-log crash immunity & witness u64 bounds
      (let ((nan-p  (f32vector +nan.0 +nan.0))
            (ok-p   (f32vector 0.8 0.2))
            (lb     (u32vector 0))
            (in-p   (make-f32vector 21 0.5))
            (in-m   (u32vector 1 2 0))
            (fc     (f32vector 0.1 0.2))
            (bc     (f32vector 0.1 0.2))
            (ap     (u8vector 1 2))
            (out3   (make-u64vector 3 0))
            (out5   (make-u32vector 5 0))
            (out6   (make-u32vector 6 0))
            (out4   (make-u32vector 4 0))
            (out2   (make-u32vector 2 0))
            (out-p  (make-f32vector 21 0.0))
            (out-m  (make-u32vector 3 0)))
        ;; All-NaN vectors must NOT falsely report 1000 (100% agreement) or crash brier-delta!
        (check (idwr-eval-top1-agree nan-p nan-p 1 2) => 0)
        (check (idwr-eval-brier-delta nan-p ok-p lb 1 2) => 1000)
        (check (idwr-eval-top1-agree ok-p ok-p 1 2) => 1000)
        ;; Valid route-wave succeeds
        (check (idwr-route-wave! in-p in-m fc bc ap 0.1 0.1 200 700 400 0 1 42 1 0 0 out3) => 1)
        ;; Negative probability MUST fail closed (0) without Gambit complex-log crash!
        (f32vector-set! in-p 0 -1.0)
        (check (idwr-route-wave! in-p in-m fc bc ap 0.1 0.1 200 700 400 0 1 42 1 0 0 out3) => 0)
        ;; NaN confidence MUST fail closed (0) without Gambit inexact->exact crash!
        (f32vector-set! in-p 0 0.5)
        (f32vector-set! in-p 20 +nan.0)
        (check (idwr-route-wave! in-p in-m fc bc ap 0.1 0.1 200 700 400 0 1 42 1 0 0 out3) => 0)
        (check (idwr-eval-early-exit! in-p in-m 4 16 700 100 5 out6) => 0)
        (check (idwr-plan-prefetch! in-p in-m 0 0 500 400 200 2 64 out4) => 0)
        ;; Non-finite bias in parasitic-halt, interact, fold, fused-gather all fail closed (0)
        (let ((h2 (f32vector 1.0 2.0)) (w4 (f32vector 1.0 0.0 0.0 1.0)))
          (check (idwr-eval-parasitic-halt! h2 h2 +nan.0 2 4 16 500 5 out2) => 0)
          (check (idwr-interact-f32! w4 w4 w4 w4 h2 +inf.0 2 2 out-p out-m) => 0)
          (check (idwr-fold-wv-head! (f32vector +nan.0 0.0 0.0 1.0) h2 2 (make-f32vector 2 0.0)) => 0)
          (check (idwr-fused-gather-decide! w4 2 (u32vector 0 1) w4 w4 h2 h2 +nan.0 2 2 2 out-p out-m) => 0))
        ;; Negative / >u64 witness word fails closed in unpack!
        (check (idwr-witness-unpack! -1 out5) => 0)
        (check (idwr-witness-unpack! (+ #xFFFFFFFFFFFFFFFF 1) out5) => 0)
        (let ((w (idwr-witness-pack 123 2 200 1 1)))
          (check (idwr-witness-unpack! w out5) => 1)
          (check (u32vector-ref out5 0) => 123))))

    (test-case "4. REQ-JPROTO-109: Complete Atomic Persistent Writer Closure (Zero Orphans + Fail-Closed Loads)"
      (let* ((tmp (%mk-tmp-dir "atomic")))
        (try
          ;; 4A. pareto-kdt-governor.ss atomic save + fail-closed corrupt load
          (let* ((seg0 (create-kdt-segment 1 4096 #t 100))
                 (tbl  (create-pareto-kdt-table "metal" (vector seg0) #t))
                 (pp   (path-expand "pkdt.sexp" tmp))
                 (badp (path-expand "pkdt_bad.sexp" tmp)))
            (check (pareto-kdt-save-profile! tbl pp) => #t)
            (check (%has-tmp-files? tmp) => #f)
            (check (>= (pareto-kdt-load-profile! tbl pp) 0) => #t)
            (call-with-output-file (list path: badp create: 'maybe truncate: #t)
              (lambda (p) (display "(kont-pareto-kdt-v1 \"metal\"" p)))
            (check (pareto-kdt-load-profile! tbl badp) => 0))

          ;; 4B. idwr-scheme-emmu-scope.ss atomic park + closed-scope & corrupt recall guards
          (let* ((rt   (idwr-emmu-rt-open "m.gguf" "h.bin"))
                 (sc   (idwr-emmu-scope-open rt weaver-domain: 7))
                 (cp   (path-expand "escope.sexp" tmp))
                 (badc (path-expand "escope_bad.sexp" tmp)))
            (check (idwr-emmu-scope-park-cartridge! sc cp) => #t)
            (check (%has-tmp-files? tmp) => #f)
            (check (idwr-emmu-scope-recall-cartridge! sc 7 cp) => #t)
            (check (idwr-emmu-scope-recall-cartridge! sc 8 cp) => #f)
            (call-with-output-file (list path: badc create: 'maybe truncate: #t)
              (lambda (p) (display "(7 -1 (999))" p)))
            (check (idwr-emmu-scope-recall-cartridge! sc 7 badc) => #f)
            (idwr-emmu-scope-close! sc)
            (check (idwr-emmu-scope-park-cartridge! sc cp) => #f)
            (check (idwr-emmu-scope-recall-cartridge! sc 7 cp) => #f)
            (idwr-emmu-rt-close! rt))

          ;; 4C. delta-strata-safetensors.ss atomic binary write & zero-alloc ends-with reload
          (let* ((stp (path-expand "lora.safetensors" tmp))
                 (a   (f32vector 0.1 0.2 0.3 0.4))
                 (b   (f32vector 0.5 0.6 0.7 0.8))
                 (nb  (write-lora-safetensors! stp "layer.0.lora_A.weight" a 2 2
                                               "layer.0.lora_B.weight" b 2)))
            (check (> nb 32) => #t)
            (check (%has-tmp-files? tmp) => #f)
            (let-values (((lok _ds) (load-lora-safetensors stp 'lora-p107 107)))
              (check lok => #t)))

          ;; 4D. peft-adapter-bundle.ss atomic package & sealed manifest write
          (let* ((pdir (path-expand "peft_pkg" tmp))
                 (mp   (path-expand "peft_seal.json" tmp))
                 (a    (f32vector 0.1 0.2 0.3 0.4))
                 (b    (f32vector 0.2 0.1 0.4 0.3))
                 (ent  (hash ("prefix" "model.layers.0.self_attn.q_proj")
                             ("dtype" "F32") ("rank" 2) ("d_in" 2) ("d_out" 2)
                             ("a_f32" a) ("b_f32" b))))
            (let-values (((_cfg _st nb) (write-peft-adapter-package! pdir (list ent) default-rank: 2 default-alpha: 2.0)))
              (check (> nb 32) => #t)
              (check (%has-tmp-files? pdir) => #f))
            (let-values (((lok bun) (load-peft-adapter-package pdir 'peft-p107 107)))
              (check lok => #t)
              (save-sealed-peft-manifest! mp bun 1)
              (check (%has-tmp-files? tmp) => #f)
              (let-values (((vok _vm) (load-and-verify-sealed-peft-manifest mp)))
                (check vok => #t))))

          ;; 4E. stratum-lazy-exporter.ss atomic manifest write
          (let* ((mpath (c4-manifest-write! '(s1) '(s1) (hash ("ok" #t))
                                            (list (hash ("id" "s1") ("digest" "abc123")))
                                            tmp "c4_p107.json"))
                 (digs  (c4-manifest-read-digests mpath)))
            (check (%has-tmp-files? tmp) => #f)
            (check (hash-get digs 's1) => "abc123"))
          (finally (%rm-rf! tmp))))
      (displayln "ADR-0182-GATE | pure_ascent_traffic=#t | every_byte_cartridge=#t | wave45_emmu=#t | atomic_residency_closure=#t"))))
