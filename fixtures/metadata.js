// 导入必要的模块
const { PublicKey } = require('@solana/web3.js');

// 定义 Metaplex Token Metadata Program 的程序 ID
const METADATA_PROGRAM_ID = new PublicKey(
  'metaqbxxUerdq28cj1RbAWkYQm3ybzjb6a8bt518x1s'
);

// 计算元数据 PDA 的函数
async function getMetadataPDA(mintAddress) {
  // 将 Mint 地址转换为 PublicKey 对象
  const mintPublicKey = new PublicKey(mintAddress);

  // 使用 findProgramAddress 方法计算 PDA
  const [metadataPDA] = await PublicKey.findProgramAddress(
    [
      Buffer.from('metadata'),
      METADATA_PROGRAM_ID.toBuffer(),
      mintPublicKey.toBuffer(),
    ],
    METADATA_PROGRAM_ID
  );

  return metadataPDA.toBase58();
}

// 主函数
(async () => {
  // 替换为您的 Token Account 地址
  const tokenAccountAddress = 'So11111111111111111111111111111111111111112';

  // 创建连接
  const connection = new Connection('https://api.mainnet-beta.solana.com');

  try {
    // 将 Token Account 地址转换为 PublicKey 对象
    const tokenAccountPublicKey = new PublicKey(tokenAccountAddress);

    // 获取账户信息
    const accountInfo = await connection.getAccountInfo(tokenAccountPublicKey);
    if (accountInfo === null) {
      console.log('无法找到指定的 Token Account');
      return;
    }

    // 验证账户数据长度是否符合 SPL Token Account 的标准
    if (accountInfo.data.length !== AccountLayout.span) {
      console.log('账户数据长度不符合 SPL Token Account 的标准');
      return;
    }

    // 解析账户数据
    const accountData = AccountLayout.decode(accountInfo.data);

    // 获取 Mint Address
    const mintPublicKey = new PublicKey(accountData.mint);

    console.log('关联的 Mint Address:', mintPublicKey.toBase58());
  } catch (error) {
    console.error('出错:', error);
  }

  try {
    const metadataPDA = await getMetadataPDA(mintAddress);
    console.log('元数据 PDA 地址:', metadataPDA);
  } catch (error) {
    console.error('计算元数据 PDA 时出错:', error);
  }
})();