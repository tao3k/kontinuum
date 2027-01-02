;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Integration Test for `Profiles.Config` (Declarative Interface Repo)
;;; + `Runtime.config` (Dynamic Configuration Interface + `--config-dir` Sync +
;;; Value-Based Declarative Migration + Closed-Loop Evolution).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/profiles/config/types
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/config-evolution
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/config/dynamic-config-cli)

(export runtime-dynamic-config-test)

(def (%aget al k)
  (let ((p (assq k al)))
    (if p (cdr p) (error "missing key" k))))

(def (%rm-rf! path)
  (when (file-exists? path)
    (if (eq? (file-info-type (file-info path #f)) 'directory)
      (begin
        (for-each (lambda (ent) (%rm-rf! (path-expand ent path)))
                  (directory-files (list path: path ignore-hidden: 'dot-and-dot-dot)))
        (delete-directory path))
      (delete-file path))))

(def runtime-dynamic-config-test
  (test-suite "Profiles.Config + Runtime.config Dynamic Configuration Interface & Evolution"
    (test-case "Auto-discovers Profiles.Config domains and enforces declarative value-based migration & tombstones"
      (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
        ;; Auto-discovered active domains without manual registration
        (check (and (memq 'serving (dynamic-config-domain-ids rt)) #t) => #t)
        (check (and (memq 'headroom (dynamic-config-domain-ids rt)) #t) => #t)
        (check (and (memq 'concurrency (dynamic-config-domain-ids rt)) #t) => #t)
        ;; 1. Declarative domain alias (`serving-policy` -> `serving`) + slot aliases (`slice-ms`, `share-pct`)
        (let-values (((ok? gen _us)
                      (dynamic-config-reload-json!
                        rt 'serving-policy "{\"slice-ms\": 0.95, \"share-pct\": 65}")))
          (check ok? => #t)
          (check gen => 2)
          (let ((p (dynamic-config-active-proto rt 'serving))
                (t (dynamic-config-telemetry rt 'serving)))
            (check (.@ p slice-us) => 950)
            (check (.@ p host-share-pct) => 65)
            (check (> (length (%aget t 'migration-notes)) 0) => #t)))
        ;; 2. Declarative retired domain tombstone (`static-beam`) fails closed
        (let-values (((ok? _g _err)
                      (dynamic-config-reload-json! rt 'static-beam "{\"slice-us\": 1000}")))
          (check ok? => #f))
        ;; 3. Declarative retired slot tombstone (`unbounded-beam-width`) fails closed
        (let-values (((ok? _g _err)
                      (dynamic-config-reload-json! rt 'serving "{\"unbounded-beam-width\": 64}")))
          (check ok? => #f))
        ;; 4. Cold-slot (`hot-swappable? = #f`) guard rejects live reload of `pool-workers` & `policy-bits`
        (let-values (((ok1 _g1 _e1)
                      (dynamic-config-reload-json! rt 'concurrency "{\"pool-workers\": 8}")))
          (check ok1 => #f))
        (let-values (((ok2 _g2 _e2)
                      (dynamic-config-reload-json! rt 'serving "{\"policy-bits\": 1}")))
          (check ok2 => #f))
        ;; Hot-swappable slot on `concurrency` succeeds cleanly!
        (let-values (((ok3 _g3 _us3)
                      (dynamic-config-reload-json! rt 'concurrency "{\"min-batch-tokenize\": 2}")))
          (check ok3 => #t)
          (check (.@ (dynamic-config-active-proto rt 'concurrency) min-batch-tokenize) => 2))))

    (test-case "Orthogonal JSON + Native Scheme POO ($computed/super) + UserCase > Evolution precedence"
      (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
        ;; Native Scheme POO overlay using `$computed(self, super)`
        (let-values (((ok? _g _us)
                      (dynamic-config-reload-scheme!
                        rt 'serving
                        "(poo-overlay
                           ($computed slice-us
                             (lambda (self super)
                               (if (< (.@ self host-share-pct) 65) 900 (super))))
                           ($computed compute-wave-pacing
                             (lambda (self super)
                               (let ((base-fn (super)))
                                 (lambda (p jitter) (+ 40 (base-fn p jitter)))))))")))
          (check ok? => #t)
          (check (.@ (dynamic-config-active-proto rt 'serving) slice-us) => 1200)
          ;; Reload JSON (`host-share-pct: 55`): reactive `$computed` recomputes slice-us -> 900!
          (let-values (((ok2 _g2 _us2)
                        (dynamic-config-reload-json! rt 'serving "{\"host-share-pct\": 55}")))
            (check ok2 => #t)
            (let ((p (dynamic-config-active-proto rt 'serving)))
              (check (.@ p slice-us) => 900)
              (check ((.@ p compute-wave-pacing) p 5) => 540))))
        ;; Precedence: Evolution writes `max-gen-tokens: 24`, then explicit UserCase locks `max-gen-tokens: 12`
        (dynamic-config-reload-evolution-json! rt 'serving "{\"max-gen-tokens\": 24}")
        (check (.@ (dynamic-config-active-proto rt 'serving) max-gen-tokens) => 24)
        (dynamic-config-reload-case-json! rt 'serving "{\"max-gen-tokens\": 12}")
        (check (.@ (dynamic-config-active-proto rt 'serving) max-gen-tokens) => 12)
        ;; Subsequent Evolution update NEVER overrides explicit UserCase lock!
        (dynamic-config-reload-evolution-json! rt 'serving "{\"max-gen-tokens\": 30, \"vsync-yield-us\": 260}")
        (check (.@ (dynamic-config-active-proto rt 'serving) max-gen-tokens) => 12)
        (check (.@ (dynamic-config-active-proto rt 'serving) vsync-yield-us) => 260)))

    (test-case "Free-layout <config-dir>/interface.ss sync, arbitrary user folders, live interface.ss edit, Evolution persistence & CLI"
      (let* ((cdir "/tmp/kontinuum-dyn-cfg-test-dir")
             (_cln (%rm-rf! cdir))
             (rt   (make-dynamic-config-runtime DefaultConfigInterface. config-dir: cdir))
             (drv  (make-config-evolution-driver rt))
             (http (make-dynamic-config-http-dispatch rt)))
        (try
          ;; 1. `kontinuum config sync --config-dir <DIR>` creates starter `interface.ss` + `.synced-domains.json`
          (check (run-kontinuum-config-subcommand! (list "sync" "--config-dir" cdir)) => 0)
          (check (file-exists? (path-expand ".synced-domains.json" cdir)) => #t)
          (check (file-exists? (path-expand "interface.ss" cdir)) => #t)
          (check (file-exists? (path-expand "defaults/serving.json" cdir)) => #t)
          ;; 2. User chooses ANY custom folder layout (zero rigid folder enforcement!) and declares it in `interface.ss`!
          (let* ((my-mac-dir (path-expand "my-mac" cdir))
                 (my-pol-dir (path-expand "my-policies" cdir))
                 (my-evo-dir (path-expand "auto-tuned" cdir))
                 (my-json    (path-expand "serving-base.json" my-mac-dir))
                 (my-scheme  (path-expand "pacing.ss" my-pol-dir))
                 (my-evo     (path-expand "chat-120hz.json" my-evo-dir))
                 (ifile      (path-expand "interface.ss" cdir)))
            (create-directory* my-mac-dir)
            (create-directory* my-pol-dir)
            (create-directory* my-evo-dir)
            ;; Note: uses old `slice-ms: 0.96` alias inside arbitrary folder — migrates purely via Interface!
            (call-with-output-file my-json (lambda (p) (display "{\"slice-ms\": 0.96, \"vsync-yield-us\": 310}" p)))
            (call-with-output-file my-scheme (lambda (p) (display "(poo-overlay (prompt-prefix \"FREE-LAYOUT-SCHEME:\"))" p)))
            (call-with-output-file ifile
              (lambda (p)
                (display "(config-interface\n" p)
                (display "  (domain serving-policy\n" p)
                (display "    (json      \"./my-mac/serving-base.json\")\n" p)
                (display "    (scheme    \"./my-policies/pacing.ss\")\n" p)
                (display "    (evolution \"./auto-tuned/chat-120hz.json\")))\n" p)))
            ;; 3. Re-syncing NEVER clobbers user's custom `interface.ss`!
            (check (run-kontinuum-config-subcommand! (list "sync" "--config-dir" cdir)) => 0)
            (check (run-kontinuum-config-subcommand! (list "check" "--config-dir" cdir)) => 0)
            (check (run-kontinuum-config-subcommand! (list "show" "--config-dir" cdir "--domain" "serving")) => 0)
            ;; Load custom `interface.ss` into `rt`
            (check (>= (dynamic-config-load-dir! rt cdir) 2) => #t)
            (check (.@ (dynamic-config-active-proto rt 'serving) slice-us) => 960)
            (check (.@ (dynamic-config-active-proto rt 'serving) prompt-prefix) => "FREE-LAYOUT-SCHEME:")
            ;; 4. Evolution persists winning partial delta directly to user's declared `./auto-tuned/chat-120hz.json`!
            (let* ((trial-fn
                     (lambda (_g p _d)
                       (let ((share (.@ p host-share-pct))
                             (mg (.@ p max-gen-tokens)))
                         (cond
                          ((= mg 1)  (values #f 4 9999 100 1024))
                          ((> share 88) (values #t 26 9500 500 2048))
                          (else      (values #t 6 (* share 10) 300 1536))))))
                   (cands
                     (list (vector "c1-base"     "{\"host-share-pct\": 70, \"max-gen-tokens\": 16}" #f)
                           (vector "c2-goodhart" "{\"max-gen-tokens\": 1}" #f)
                           (vector "c3-stutter"  "{\"host-share-pct\": 95}" #f)
                           (vector "c4-winner"   "{\"host-share-pct\": 80, \"vsync-yield-us\": 220}" #f)))
                   (tr (config-evo-adapt-case! drv 'serving 'chat-120hz cands trial-fn)))
              (check (cadr (list-ref tr 0)) => 'promoted)
              (check (cadr (list-ref tr 1)) => 'goodhart-rolled-back)
              (check (cadr (list-ref tr 2)) => 'stutter-rolled-back)
              (check (cadr (list-ref tr 3)) => 'promoted)
              (check (file-exists? my-evo) => #t))
            ;; 5. Live watch detects edit to `interface.ss` OR referenced `.json` -> zero-restart auto-reload!
            (dynamic-config-watch-dir! rt cdir)
            (thread-sleep! 1.1)
            (call-with-output-file my-json (lambda (p) (display "{\"slice-ms\": 0.88, \"vsync-yield-us\": 333}" p)))
            (check (>= (dynamic-config-poll-watched! rt) 1) => #t)
            (check (.@ (dynamic-config-active-proto rt 'serving) slice-us) => 880)
            ;; 6. `bootstrap-serve-dynamic-config!` boots fresh server directly from `<dir>/interface.ss`!
            (let-values (((rt2 n-loaded) (bootstrap-serve-dynamic-config! cdir)))
              (check (>= n-loaded 3) => #t)
              (check (.@ (dynamic-config-active-proto rt2 'serving) host-share-pct) => 80)
              (check (.@ (dynamic-config-active-proto rt2 'serving) slice-us) => 880)
              (check (.@ (dynamic-config-active-proto rt2 'serving) prompt-prefix) => "FREE-LAYOUT-SCHEME:")))
          ;; 7. HTTP Admin dispatch works cleanly
          (let-values (((c1 _ct1 _b1) (http "GET" "/v1/admin/config/serving" "")))
            (check c1 => 200))
          (let-values (((c2 _ct2 _b2) (http "POST" "/v1/admin/config/serving/json" "{\"slice-us\": 920}")))
            (check c2 => 200))
          (let-values (((c3 _ct3 _b3) (http "POST" "/v1/admin/config/serving/json" "{\"unbounded-beam-width\": 64}")))
            (check c3 => 422))
          (let-values (((c4 _ct4 _b4) (http "POST" "/v1/admin/config/serving/rollback" "")))
            (check c4 => 200))
          (let ((tel (dynamic-config-telemetry rt 'serving)))
            (check (%aget tel 'weight-reloads) => 0)
            (check (%aget tel 'torn-reads) => 0)
            (check (%aget tel 'broken-activations) => 0))
          ;; 8. Ceiling XXVIII (M13-M17) contract enforcement & transparent diagnostics
          (let-values (((ok-m13 _g13 _i13)
                        (dynamic-config-reload-json! rt 'serving "{\"fact-projection-mode\": \"unconstrained-prose-regex\"}")))
            (check ok-m13 => #f))
          (let-values (((ok-m14a _g14a _i14a)
                        (dynamic-config-reload-json! rt 'serving "{\"rewind-role-boundary\": false}")))
            (check ok-m14a => #f))
          (let-values (((ok-m14b _g14b _i14b)
                        (dynamic-config-reload-json! rt 'serving "{\"raw-in-think-inject\": true}")))
            (check ok-m14b => #f))
          (let-values (((ok-m15 _g15 _i15)
                        (dynamic-config-reload-json! rt 'serving "{\"gdn-snapshot-slots\": 64}")))
            (check ok-m15 => #f))
          (let-values (((ok-m16-bad _g16b _i16b)
                        (dynamic-config-reload-json! rt 'serving "{\"enable-thinking\": true, \"thinking-max-tokens\": 20}")))
            (check ok-m16-bad => #f))
          (let-values (((ok-m16-good _g16g _i16g)
                        (dynamic-config-reload-json! rt 'serving
                          "{\"enable-thinking\": true, \"thinking-max-tokens\": 512, \"answer-max-tokens\": 160, \"gdn-snapshot-slots\": 8}")))
            (check ok-m16-good => #t)
            (let ((p-m16 (dynamic-config-active-proto rt 'serving)))
              (check (.@ p-m16 enable-thinking) => #t)
              (check (.@ p-m16 thinking-max-tokens) => 512)
              (check (.@ p-m16 answer-max-tokens) => 160)
              (check (.@ p-m16 gdn-snapshot-slots) => 8)))
          ;; M17: Evolution rejection MUST carry non-empty transparent diagnostic reason
          (let* ((drv-m17 (make-config-evolution-driver rt))
                 (tr-m17  (config-evo-adapt-case!
                            drv-m17 'serving 'ceiling28-m17
                            (list (vector "m16-truncated-think"
                                          "{\"enable-thinking\": true, \"thinking-max-tokens\": 16}" #f))
                            (lambda (_g _p _d) (values #t 1 100000 10 1000)))))
            (check (cadar tr-m17) => 'contract-rejected)
            (check (and (string? (cadddr (car tr-m17)))
                        (> (string-length (cadddr (car tr-m17))) 0))
                   => #t))
          (finally (%rm-rf! cdir)))))))
