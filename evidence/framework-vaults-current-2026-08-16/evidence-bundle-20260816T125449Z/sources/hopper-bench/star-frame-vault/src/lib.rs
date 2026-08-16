//! Star Frame 0.30 implementation of the shared benchmark vault contract.

use star_frame::prelude::*;
use star_frame::program::system;

#[derive(StarFrameProgram)]
#[program(
    instruction_set = VaultInstructionSet,
    id = "33333333333333333333333333333333333333333333"
)]
pub struct VaultProgram;

#[derive(InstructionSet)]
#[ix_set(use_repr, skip_idl)]
#[repr(u8)]
pub enum VaultInstructionSet {
    Deposit(Deposit) = 0,
    Withdraw(Withdraw) = 1,
}

#[derive(Debug, GetSeeds, Clone)]
#[get_seeds(seed_const = b"vault")]
pub struct VaultSeeds {
    pub user: Pubkey,
}

#[derive(BorshSerialize, BorshDeserialize, Debug, Copy, Clone, InstructionArgs)]
pub struct Deposit {
    #[ix_args(&run)]
    pub amount: u64,
}

#[derive(AccountSet, Debug)]
pub struct DepositAccounts {
    pub user: Mut<Signer>,
    #[validate(arg = Seeds(VaultSeeds { user: *self.user.pubkey() }))]
    pub vault: Seeded<Mut<AccountInfo>, VaultSeeds>,
    pub system_program: Program<System>,
}

#[star_frame_instruction]
fn Deposit(accounts: &mut DepositAccounts, amount: &u64) -> Result<()> {
    System::cpi(
        system::Transfer { lamports: *amount },
        system::TransferCpiAccounts {
            funder: *accounts.user.account_info(),
            recipient: *accounts.vault.account_info(),
        },
        None,
    )
    .invoke()?;
    Ok(())
}

#[derive(BorshSerialize, BorshDeserialize, Debug, Copy, Clone, InstructionArgs)]
pub struct Withdraw {
    #[ix_args(&run)]
    pub amount: u64,
}

#[derive(AccountSet, Debug)]
pub struct WithdrawAccounts {
    pub user: Mut<Signer>,
    #[validate(arg = Seeds(VaultSeeds { user: *self.user.pubkey() }))]
    pub vault: Seeded<Mut<AccountInfo>, VaultSeeds>,
}

#[star_frame_instruction]
fn Withdraw(accounts: &mut WithdrawAccounts, amount: &u64) -> Result<()> {
    let vault = accounts.vault.account_info();
    let user = accounts.user.account_info();
    let vault_next = vault
        .lamports()
        .checked_sub(*amount)
        .ok_or(ProgramError::InsufficientFunds)?;
    let user_next = user
        .lamports()
        .checked_add(*amount)
        .ok_or(ProgramError::ArithmeticOverflow)?;
    *vault.try_borrow_mut_lamports()? = vault_next;
    *user.try_borrow_mut_lamports()? = user_next;
    Ok(())
}
