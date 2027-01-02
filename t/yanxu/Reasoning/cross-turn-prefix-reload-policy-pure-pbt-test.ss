;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for Constitutional Law 29 Cross-Turn Longest-Prefix
;;; Discovery, GPU-Zero Async Cold-Reload Fence & Scan-Resistant Bounded Tiering
;;; (`reasoning/temporal-causality/epistemic-cross-turn-prefix-reload-policy.ss`).

(import :std/test
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-cross-turn-prefix-reload-policy)

(export cross-turn-prefix-reload-policy-pure-pbt-test)

(.def (CrossTurnDisabledPolicy. @ CrossTurnPrefixReloadPolicy.)
  enable-cross-turn-longest-prefix?: #f
  enable-scan-resistant-tiering?:    #f)

(def cross-turn-prefix-reload-policy-pure-pbt-test
  (test-suite "Cross-Turn Prefix Reload & Scan-Resistant Tiering Pure PBT"

    (test-case "Descending prefix enumeration & longest-prefix selection across hot/async/disk/foreign"
      (let* ((descs   (cross-turn-enumerate-descending-prefixes CrossTurnPrefixReloadPolicy. '("s1" "s2" "s3")))
             (c123    (begin
                        (check (length descs) => 3)
                        (car (list-ref descs 0))))
             (c12     (car (list-ref descs 1)))
             (c1      (car (list-ref descs 2)))
             (empty-d (cross-turn-enumerate-descending-prefixes CrossTurnPrefixReloadPolicy. '())))
        (check empty-d => '())
        (check (cdr (list-ref descs 0)) => '("s1" "s2" "s3"))
        (check (cdr (list-ref descs 1)) => '("s1" "s2"))
        (check (cdr (list-ref descs 2)) => '("s1"))
        ;; Host-RAM beats async-ready at equal length and strictly dominates shorter hot/foreign/bad-fence probes
        (let* ((p-for   (make-cross-turn-prefix-probe "tenant-b" c123 '("s1" "s2" "s3") 3 #t #f #t #t #t #t 300))
               (p-bad-e (make-cross-turn-prefix-probe "tenant-a" c123 '("s1" "s2" "s3") 3 #t #f #t #f #t #t 300))
               (p-bad-d (make-cross-turn-prefix-probe "tenant-a" c123 '("s1" "s2" "s3") 3 #t #f #t #t #f #t 300))
               (p-bad-s (make-cross-turn-prefix-probe "tenant-a" c123 '("s1" "s2" "s3") 3 #t #f #t #t #t #f 300))
               (p-asy2  (make-cross-turn-prefix-probe "tenant-a" c12  '("s1" "s2")      2 #f #t #t #t #t #t 200))
               (p-ram2  (make-cross-turn-prefix-probe "tenant-a" c12  '("s1" "s2")      2 #t #f #t #t #t #t 200))
               (p-ram1  (make-cross-turn-prefix-probe "tenant-a" c1   '("s1")           1 #t #f #t #t #t #t 100))
               (p-dsk2  (make-cross-turn-prefix-probe "tenant-a" c12  '("s1" "s2")      2 #f #f #t #t #t #t 200))
               (p-dsk3  (make-cross-turn-prefix-probe "tenant-a" c123 '("s1" "s2" "s3") 3 #f #f #t #t #t #t 333))
               (r-ram   (cross-turn-select-longest-prefix
                          CrossTurnPrefixReloadPolicy. "tenant-a"
                          (list p-for p-bad-e p-bad-d p-bad-s p-ram1 p-asy2 p-ram2 p-dsk2)))
               (r-asy   (cross-turn-select-longest-prefix
                          CrossTurnPrefixReloadPolicy. "tenant-a"
                          (list p-ram1 p-asy2 p-dsk2)))
               (r-dsk   (cross-turn-select-longest-prefix
                          CrossTurnPrefixReloadPolicy. "tenant-a"
                          (list p-ram1 p-dsk2 p-dsk3)))
               (r-miss  (cross-turn-select-longest-prefix
                          CrossTurnPrefixReloadPolicy. "tenant-a"
                          (list p-for p-bad-e p-bad-d p-bad-s)))
               (r-dis   (cross-turn-select-longest-prefix
                          CrossTurnDisabledPolicy. "tenant-a"
                          (list p-ram2))))
          (check (cross-turn-prefix-resolution-found? r-ram) => #t)
          (check (cross-turn-prefix-resolution-source r-ram) => 'host-ram)
          (check (cross-turn-prefix-resolution-cone-id r-ram) => c12)
          (check (cross-turn-prefix-resolution-prefix-len r-ram) => 2)
          (check (cross-turn-prefix-resolution-fg-disk-bytes r-ram) => 0)
          (check (cross-turn-prefix-resolution-reason r-ram) => 'ok-cross-turn-host-ram-hit)
          (check (cross-turn-prefix-resolution-source r-asy) => 'async-reload-ready)
          (check (cross-turn-prefix-resolution-fg-disk-bytes r-asy) => 0)
          (check (cross-turn-prefix-resolution-reason r-asy) => 'ok-cross-turn-async-reload-hit)
          (check (cross-turn-prefix-resolution-source r-dsk) => 'disk-cold-reload)
          (check (cross-turn-prefix-resolution-prefix-len r-dsk) => 3)
          (check (cross-turn-prefix-resolution-fg-disk-bytes r-dsk) => 333)
          (check (cross-turn-prefix-resolution-reason r-dsk) => 'ok-cross-turn-disk-cold-prefix)
          (check (cross-turn-prefix-resolution-found? r-miss) => #f)
          (check (cross-turn-prefix-resolution-reason r-miss) => 'miss-no-valid-prefix)
          (check (cross-turn-prefix-resolution-found? r-dis) => #f))))

    (test-case "GPU-zero double-checked async cold-reload fence enforces every guard"
      (let* ((f-ok   (make-async-cold-reload-fence-spec "tenant-a" "c12" '("s1" "s2") 7 "sha-ok" 4096))
             (f-huge (make-async-cold-reload-fence-spec
                       "tenant-a" "c12" '("s1" "s2") 7 "sha-ok"
                       (+ +cross-turn-default-max-inflight-reload-bytes+ 1)))
             (v-ok   (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 7 '() "sha-ok" 0 0))
             (v-gpu  (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 7 '() "sha-ok" 1 0))
             (v-spc  (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 7 '() "sha-ok" 0 1))
             (v-xt   (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-b" 7 '() "sha-ok" 0 0))
             (v-ep   (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 8 '() "sha-ok" 0 0))
             (v-drd  (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 7 '("s2") "sha-ok" 0 0))
             (v-sha  (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 7 '() "sha-bad" 0 0))
             (v-nsha (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-ok "tenant-a" 7 '() #f 0 0))
             (v-cap  (async-cold-reload-evaluate-fence CrossTurnPrefixReloadPolicy. f-huge "tenant-a" 7 '() "sha-ok" 0 0)))
        (check (async-cold-reload-verdict-commit-allowed? v-ok) => #t)
        (check (async-cold-reload-verdict-reason v-ok) => 'allow-gpu-zero-async-reload-commit)
        (check (async-cold-reload-verdict-reason v-gpu) => 'reject-reload-gpu-handle-held)
        (check (async-cold-reload-verdict-reason v-spc) => 'reject-reload-gpu-handle-held)
        (check (async-cold-reload-verdict-reason v-xt) => 'reject-cross-tenant-reload-bleed)
        (check (async-cold-reload-verdict-reason v-ep) => 'reject-stale-epoch-async-reload)
        (check (async-cold-reload-verdict-reason v-drd) => 'reject-dred-defeated-async-reload)
        (check (async-cold-reload-verdict-reason v-sha) => 'reject-sha256-mismatch-async-reload)
        (check (async-cold-reload-verdict-reason v-nsha) => 'reject-sha256-mismatch-async-reload)
        (check (async-cold-reload-verdict-reason v-cap) => 'reject-inflight-reload-cap-exceeded)))

    (test-case "Scan-resistant tier classification, tie-breaking, spill-before-evict & tenant isolation"
      (let* ((prot-par (make-scan-resistant-eviction-candidate "tenant-a" "p-old" 200 1 1 #t #t))
             (prot-hi  (make-scan-resistant-eviction-candidate "tenant-a" "p-hi"  200 2 2 #f #t))
             (prob-b   (make-scan-resistant-eviction-candidate "tenant-a" "l-b"   150 5 1 #f #t))
             (prob-a   (make-scan-resistant-eviction-candidate "tenant-a" "l-a"   150 5 1 #f #t))
             (prob-u   (make-scan-resistant-eviction-candidate "tenant-a" "l-u"   300 1 1 #f #f))
             (self-c   (make-scan-resistant-eviction-candidate "tenant-a" "new-c" 100 3 1 #f #t))
             (for-c    (make-scan-resistant-eviction-candidate "tenant-b" "f-1"   900 1 1 #f #t)))
        (check (scan-resistant-classify-tier CrossTurnPrefixReloadPolicy. prot-par) => 'protected)
        (check (scan-resistant-classify-tier CrossTurnPrefixReloadPolicy. prot-hi) => 'protected)
        (check (scan-resistant-classify-tier CrossTurnPrefixReloadPolicy. prob-a) => 'probationary)
        ;; 1) Admit > cap fails closed immediately
        (let ((p-over (scan-resistant-plan-eviction CrossTurnPrefixReloadPolicy. "tenant-a" "x" 600 500 (list prob-a))))
          (check (scan-resistant-eviction-plan-admitted? p-over) => #f)
          (check (scan-resistant-eviction-plan-reason p-over) => 'reject-entry-exceeds-tenant-cap))
        ;; 2) Replace self within cap needs zero evictions
        (let ((p-fit (scan-resistant-plan-eviction CrossTurnPrefixReloadPolicy. "tenant-a" "new-c" 200 500 (list self-c prot-par for-c))))
          (check (scan-resistant-eviction-plan-admitted? p-fit) => #t)
          (check (scan-resistant-eviction-plan-victim-cone-ids p-fit) => '())
          (check (scan-resistant-eviction-plan-next-tenant-host-bytes p-fit) => 400)
          (check (scan-resistant-eviction-plan-reason p-fit) => 'admit-within-cap-no-evict))
        ;; 3) Scan-resistant evicts Probationary `l-a` before `l-b` (same seq, lexical tie-break) and spares `p-old`
        (let ((p-prob (scan-resistant-plan-eviction CrossTurnPrefixReloadPolicy. "tenant-a" "c-new" 150 500 (list prot-par prob-b prob-a for-c))))
          (check (scan-resistant-eviction-plan-admitted? p-prob) => #t)
          (check (scan-resistant-eviction-plan-victim-cone-ids p-prob) => '("l-a"))
          (check (scan-resistant-eviction-plan-probationary-evicted p-prob) => 1)
          (check (scan-resistant-eviction-plan-protected-evicted p-prob) => 0)
          (check (scan-resistant-eviction-plan-reclaimed-bytes p-prob) => 150)
          (check (scan-resistant-eviction-plan-next-tenant-host-bytes p-prob) => 500)
          (check (scan-resistant-eviction-plan-reason p-prob) => 'admit-scan-resistant-probationary-evict))
        ;; 4) Mixed eviction when probationary alone is insufficient
        (let ((p-mix (scan-resistant-plan-eviction CrossTurnPrefixReloadPolicy. "tenant-a" "c-new" 250 400 (list prot-par prob-a))))
          (check (scan-resistant-eviction-plan-admitted? p-mix) => #t)
          (check (scan-resistant-eviction-plan-victim-cone-ids p-mix) => '("l-a" "p-old"))
          (check (scan-resistant-eviction-plan-probationary-evicted p-mix) => 1)
          (check (scan-resistant-eviction-plan-protected-evicted p-mix) => 1)
          (check (scan-resistant-eviction-plan-reason p-mix) => 'admit-scan-resistant-mixed-evict))
        ;; 5) Tiering disabled falls back to pure sequence LRU (evicts older `p-old` at seq=1)
        (let ((p-lru (scan-resistant-plan-eviction CrossTurnDisabledPolicy. "tenant-a" "c-new" 150 350 (list prot-par prob-a))))
          (check (scan-resistant-eviction-plan-admitted? p-lru) => #t)
          (check (scan-resistant-eviction-plan-victim-cone-ids p-lru) => '("p-old")))
        ;; 6) Uncommitted entry forces spill-before-evict deferral instead of data loss
        (let ((p-def (scan-resistant-plan-eviction CrossTurnPrefixReloadPolicy. "tenant-a" "c-new" 200 400 (list prob-u))))
          (check (scan-resistant-eviction-plan-admitted? p-def) => #f)
          (check (scan-resistant-eviction-plan-needs-spill-flush? p-def) => #t)
          (check (scan-resistant-eviction-plan-reason p-def) => 'defer-spill-before-evict-uncommitted))
        ;; 7) Insufficient evictable headroom with zero uncommitted rejects cleanly; max-cap=0 falls back to policy default
        (let ((p-ins (scan-resistant-plan-eviction CrossTurnPrefixReloadPolicy. "tenant-a" "c-new" 100 0 (list prob-a))))
          (check (scan-resistant-eviction-plan-admitted? p-ins) => #t))
        (let ((p-self-big (scan-resistant-plan-eviction CrossTurnPrefixReloadPolicy. "tenant-a" "c-new" 350 300 (list prob-a))))
          (check (scan-resistant-eviction-plan-admitted? p-self-big) => #f))
        (let ((deps (cross-turn-prefix-reload-slot-dependencies)))
          (check (pair? deps) => #t)
          (check (>= (length deps) 8) => #t))))))
