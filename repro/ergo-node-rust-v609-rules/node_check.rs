//! Runs each row of cases.tsv through the node's own block-transaction parser and transaction validator
//! (`parse_block_transactions`, `validate_single_transaction`) and prints ACCEPT or REJECT.
//! Row: name, block height, verdict of ergo v6.0.9, spent boxes and data boxes (hex, comma separated), transaction (hex).
use ergo_chain_types::{
    ec_point, ADDigest, AutolykosSolution, BlockId, Digest32, EcPoint, Header, PreHeader, Votes,
};
use ergo_lib::chain::ergo_state_context::{ErgoStateContext, Headers};
use ergo_lib::chain::parameters::Parameters;
use ergo_lib::ergotree_ir::chain::ergo_box::ErgoBox;
use ergo_validation::{deserialize_box, parse_block_transactions, validate_single_transaction};
use sigma_ser::vlq_encode::WriteSigmaVlqExt;

const TIMESTAMP: u64 = 1_798_735_526_613;
const N_BITS: u32 = 117_707_472;

fn header(height: u32) -> Header {
    Header {
        version: 4,
        id: BlockId(Digest32::zero()),
        parent_id: BlockId(Digest32::zero()),
        ad_proofs_root: Digest32::zero(),
        state_root: ADDigest::zero(),
        transaction_root: Digest32::zero(),
        timestamp: TIMESTAMP - 1,
        n_bits: N_BITS,
        height,
        extension_root: Digest32::zero(),
        autolykos_solution: AutolykosSolution {
            miner_pk: Box::new(EcPoint::default()),
            pow_onetime_pk: None,
            nonce: vec![0u8; 8],
            pow_distance: None,
        },
        votes: Votes([0, 0, 0]),
        unparsed_bytes: Box::new([]),
    }
}

fn boxes(field: &str) -> Result<Vec<ErgoBox>, String> {
    field
        .split(',')
        .filter(|b| !b.is_empty())
        .map(|b| deserialize_box(&hex::decode(b).unwrap()).map_err(|e| format!("box: {e}")))
        .collect()
}

fn verdict(height: u32, spent: &str, data: &str, tx: &[u8]) -> Result<u64, String> {
    // a BlockTransactions section of block version 4 that holds this one transaction
    let mut section = vec![0u8; 32];
    section.put_u32(10_000_000 + 4).unwrap();
    section.put_u32(1).unwrap();
    section.extend_from_slice(tx);
    let parsed = parse_block_transactions(&section).map_err(|e| format!("parse: {e}"))?;
    let pre_header = PreHeader {
        version: 4,
        parent_id: BlockId(Digest32::zero()),
        timestamp: TIMESTAMP,
        n_bits: N_BITS,
        height,
        miner_pk: Box::new(ec_point::generator()),
        votes: Votes([0, 0, 0]),
    };
    let parameters = Parameters::new(
        4,
        1_250_000,
        360,
        512 * 1024,
        1_000_000,
        100,
        2000,
        100,
        100,
    );
    let headers = Headers::from_vec(vec![header(height - 1)]).unwrap();
    let context = ErgoStateContext::new(pre_header, headers, parameters);
    validate_single_transaction(
        &parsed.transactions[0],
        boxes(spent)?,
        boxes(data)?,
        &context,
    )
    .map_err(|e| e.to_string())
}

fn main() {
    let path = std::env::args()
        .nth(1)
        .expect("usage: node_check <cases.tsv>");
    for line in std::fs::read_to_string(path).unwrap().lines() {
        let f: Vec<&str> = line.split('\t').collect();
        let tx = hex::decode(f[5]).unwrap();
        let (word, why) = match verdict(f[1].parse().unwrap(), f[3], f[4], &tx) {
            Ok(_) => ("ACCEPT", String::new()),
            Err(e) => ("REJECT", e.split_whitespace().collect::<Vec<_>>().join(" ")),
        };
        println!("RESULT {} {} v6.0.9={} node={word}", f[0], f[1], f[2]);
        if !why.is_empty() {
            println!("  reason: {}", why.chars().take(300).collect::<String>());
        }
    }
}
