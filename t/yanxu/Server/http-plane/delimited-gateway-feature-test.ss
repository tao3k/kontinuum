;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (prefix-in :tao3k/kontinuum/server/http-plane/interface hp.))
(export delimited-control-module-test)

(def delimited-control-module-test
  (test-suite "Server.http-plane (+delimited-gateway)"
    (test-case "HttpPlaneWithFeatures. refines +delimited-gateway via canonical Yuanxu Feature"
      (check (hp.http-plane-admissible?) => #t)
      (check (hp.http-plane-feature-enabled? 'delimited-gateway) => #t)
      (let ((dg (.@ hp.HttpPlaneWithFeatures. delimited-gateway)))
        (check (object? dg) => #t)
        (check (.@ dg feature) => 'delimited-gateway)
        (check (.@ dg control-substrate) => 'std-control-native-prompts)
        (check (not (not (member 'worker-sigkill-crash-recovery (.@ dg capabilities)))) => #t)
        (check (not (not (member 'entropy-gated-branch-pruning (.@ dg capabilities)))) => #t)
        (check (object? (.@ dg policy)) => #t)))))
