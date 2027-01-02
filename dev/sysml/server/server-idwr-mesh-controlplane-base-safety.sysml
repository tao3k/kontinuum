// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerIdwrMeshControlplaneBaseSafety {
  requirement def ControlPlaneProtocolBaseLutAndMetricsSafety {
    doc /* server/http-plane/features/cluster-gateway/controlplane-protocol-base.ss enforces O(1) HTTP
         * status-line LUT dispatch, single-pass reload path traversal and
         * control-char rejection, and validated single-pass Prometheus output. */
  }

  part def ControlPlaneProtocolBaseEngine {
    attribute sourcePath : String = "server/http-plane/features/cluster-gateway/controlplane-protocol-base.ss";
    attribute leanProof  : String = "dev/proofs/lean/PortableCheckpointMigration.lean";
    attribute quintSpec  : String = "dev/proofs/quint/server_idwr_mesh_controlplane_base_safety_spec.qnt";
  }
}
