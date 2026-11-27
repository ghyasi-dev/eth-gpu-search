// =============================================================================
// UltrafastSecp256k1 OpenCL -- Zero-Knowledge Proof Kernels
// =============================================================================
// ZK proof primitives for OpenCL:
//   1. Knowledge proof (Schnorr sigma protocol) -- prove + verify
//   2. DLEQ proof (discrete log equality) -- prove + verify
//   3. Bulletproof range proof (64-bit) -- verify
//
// Depends on: secp256k1_extended.cl (which includes field, point, scalar, SHA-256)
// Uses 4x64-bit limbs (ulong) -- matching existing OpenCL convention.
// =============================================================================

#include "secp256k1_extended.cl"

// Alias: existing code uses jacobian_add_impl, point.cl defines point_add_impl
#define jacobian_add_impl point_add_impl

// =============================================================================
// ZK Proof Structures
// =============================================================================

typedef struct {
    uchar rx[32];  // R.x (x-coordinate of nonce point, even Y)
    Scalar s;       // response scalar
} ZKKnowledgeProof;

typedef struct {
    Scalar e;  // challenge
    Scalar s;  // response
} ZKDLEQProof;

// =============================================================================
// Helper: Jacobian to Affine (inline)
// =============================================================================

static inline void jacobian_to_affine_impl(const JacobianPoint* p,
                                     FieldElement* ax, FieldElement* ay) {
    FieldElement z_inv, z_inv2, z_inv3;
    field_inv_impl(&z_inv, &p->z);
    field_sqr_impl(&z_inv2, &z_inv);
    field_mul_impl(&z_inv3, &z_inv2, &z_inv);
    field_mul_impl(ax, &p->x, &z_inv2);
    field_mul_impl(ay, &p->y, &z_inv3);
}

// =============================================================================
// Helper: Point to Compressed (33 bytes: prefix || x)
// =============================================================================

static inline void point_to_compressed_impl(const JacobianPoint* p,
                                      uchar out[33]) {
    if (point_is_infinity(p)) {
        for (int i = 0; i < 33; ++i) out[i] = 0;
        return;
    }
    FieldElement ax, ay;
    jacobian_to_affine_impl(p, &ax, &ay);

    uchar y_bytes[32];
    field_to_bytes_impl(&ay, y_bytes);
    out[0] = (y_bytes[31] & 1) ? 0x03 : 0x02;
    field_to_bytes_impl(&ax, out + 1);
}

// --- trimmed: ZK proofs / bulletproofs removed (unused by BIP39->ETH path) ---

static inline void field_from_bytes_impl(const uchar bytes[32], FieldElement* out) {
    for (int i = 0; i < 4; i++) {
        ulong limb = 0;
        int base = (3 - i) * 8;
        for (int j = 0; j < 8; j++)
            limb = (limb << 8) | (ulong)bytes[base + j];
        out->limbs[i] = limb;
    }
}


