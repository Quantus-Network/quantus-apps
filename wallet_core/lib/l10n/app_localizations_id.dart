// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Indonesian (`id`).
class AppLocalizationsId extends AppLocalizations {
  AppLocalizationsId([String locale = 'id']) : super(locale);

  @override
  String get walletInitErrorTitle => 'Wallet Bermasalah';

  @override
  String get walletInitErrorMessage => 'Tidak dapat membaca seed phrase Anda dari perangkat ini.';

  @override
  String get walletInitErrorRemoveWallet => 'Hapus Wallet';

  @override
  String get desktopWalletInitErrorRemoveWallet => 'Hapus Wallet…';

  @override
  String get walletInitErrorRemoveTitle => 'Hapus semua wallet dari perangkat ini?';

  @override
  String get walletInitErrorRemoveBody => 'Ini tidak dapat dibatalkan.';

  @override
  String get walletInitErrorRemoveConfirm => 'Hapus';

  @override
  String get authUseDeviceBiometricsToUnlock => 'Gunakan biometrik untuk mengakses wallet';

  @override
  String get authAuthenticating => 'Mengotentikasi...';

  @override
  String get authUnlockWallet => 'Buka Wallet';

  @override
  String get authAuthorizationRequired => 'Otorisasi \n Diperlukan';

  @override
  String get welcomeTagline => 'Uang Terenkripsi Aman Kuantum';

  @override
  String get welcomeCreateNewWallet => 'Buat Wallet Baru';

  @override
  String get welcomeImportWallet => 'Impor Wallet';

  @override
  String get createWalletCautionHeadline => 'Jaga Kerahasiaan Seed Phrase Anda';

  @override
  String get createWalletCautionBullet1 =>
      'Jika Anda kehilangan perangkat ini, seed phrase adalah satu-satunya cara kembali';

  @override
  String get createWalletCautionBullet2 =>
      'Siapa pun yang mendapatkannya akan memiliki kendali penuh atas dana Anda, secara permanen';

  @override
  String get createWalletCautionBullet3 => 'Tuliskan dan simpan di tempat yang aman. Jangan simpan secara digital';

  @override
  String get createWalletCautionCheckbox =>
      'Saya memahami bahwa siapa pun yang memiliki seed phrase saya dapat mengakses wallet saya. Saya akan menyimpannya dengan aman.';

  @override
  String createWalletRecoveryPhraseSaveError(String error) {
    return 'Gagal menyimpan wallet: $error';
  }

  @override
  String get recoveryPhraseBodyInstructions =>
      'Tuliskan kata-kata ini secara berurutan dan simpan di tempat yang hanya Anda yang bisa akses. Jangan screenshot atau salin ke aplikasi catatan.';

  @override
  String get recoveryPhraseBodyCopy => 'Salin';

  @override
  String get recoveryPhraseBodyTapToReveal => 'Ketuk untuk menampilkan';

  @override
  String get recoveryPhraseBodyCopiedMessage => 'Seed phrase disalin ke clipboard';

  @override
  String get importWalletAppBarTitle => 'Impor Wallet';

  @override
  String get importWalletDescription => 'Pulihkan wallet yang ada dengan seed phrase 12 atau 24 kata Anda';

  @override
  String get importWalletHint => 'Ketik atau tempel seed phrase Anda. Pisahkan kata dengan spasi.';

  @override
  String get importWalletButton => 'Impor';

  @override
  String get importWalletValidationError => 'Seed phrase harus 12 atau 24 kata';

  @override
  String get importWalletInvalidPhrase => 'Seed phrase ini tidak valid. Periksa kata-katanya dan urutannya.';

  @override
  String get importWalletScanFailedTitle => 'Pemindaian akun gagal';

  @override
  String get importWalletScanFailedBody =>
      'Kami tidak dapat terhubung ke jaringan untuk mencari akun Anda. Coba lagi sekarang, atau lewati dan aplikasi akan memindai lagi saat dibuka berikutnya.';

  @override
  String get importWalletScanRetry => 'Coba lagi';

  @override
  String get importWalletScanSkip => 'Lewati';

  @override
  String homeError(String error) {
    return 'Gagal: $error';
  }

  @override
  String get homeNoActiveAccount => 'Tidak ada akun aktif';

  @override
  String get homeErrorLoadingBalance => 'Gagal memuat saldo';

  @override
  String get homeBackupReminder => 'Cadangkan seed phrase Anda';

  @override
  String get homeBackupFollowUp => 'Apakah seed phrase Anda sudah dicadangkan?';

  @override
  String get backupNudgeBody => 'Seed phrase memulihkan dana Anda jika Anda kehilangan perangkat ini';

  @override
  String get backupSheetBody =>
      '24 kata, satu-satunya cara kembali jika Anda kehilangan perangkat ini. Siapa pun yang memilikinya mengendalikan dana Anda.';

  @override
  String get backupResponsibility => 'Kekuatan besar membawa tanggung jawab besar';

  @override
  String get backupShowPhrase => 'Tampilkan seed phrase saya';

  @override
  String get backupShowPrivately => 'Saya di tempat pribadi, tampilkan';

  @override
  String get backupRemindLater => 'Ingatkan saya nanti';

  @override
  String get backupPrivacy =>
      'Apakah ada kamera atau orang di sekitar Anda? Pastikan hanya Anda yang bisa melihat layar ini.';

  @override
  String get backupSaveFailed => 'Pengingat tidak dapat disimpan. Silakan coba lagi.';

  @override
  String get networkStatusOfflineBanner => 'Offline · menampilkan saldo terakhir';

  @override
  String get homeReceive => 'Terima';

  @override
  String get homeSend => 'Kirim';

  @override
  String get homeSwap => 'Tukar';

  @override
  String get homeActivityTitle => 'Aktivitas';

  @override
  String get homeActivityViewAll => 'Lihat Semua';

  @override
  String get homeActivityErrorLoading => 'Gagal memuat transaksi';

  @override
  String get homeActivityRetry => 'Coba Lagi';

  @override
  String get homeActivityEmptyTitle => 'Belum Ada Transaksi';

  @override
  String homeActivityEmptyMessage(String tokenSymbol) {
    return 'Aktivitas Anda akan muncul di sini setelah Anda mengirim atau menerima $tokenSymbol.';
  }

  @override
  String get accountsSheetTitle => 'Akun';

  @override
  String get accountsSheetFailedLoadAccounts => 'Gagal memuat akun.';

  @override
  String get accountsSheetFailedLoadActiveAccount => 'Gagal memuat akun aktif.';

  @override
  String get accountsSheetNoAccountsFound => 'Tidak ada akun ditemukan.';

  @override
  String get accountsSheetAddAccount => 'Tambah Akun';

  @override
  String get accountsSheetBalanceUnavailable => 'Saldo tidak tersedia';

  @override
  String accountsSheetBalance(String balance, String symbol) {
    return '$balance $symbol';
  }

  @override
  String accountsSheetWallet(int number) {
    return 'Wallet $number';
  }

  @override
  String accountsSheetKeystoneWallet(int number) {
    String _temp0 = intl.Intl.pluralLogic(number, locale: localeName, other: 'Cold Wallet $number', one: 'Cold Wallet');
    return '$_temp0';
  }

  @override
  String get accountsScreenActiveWallet => 'Wallet Aktif';

  @override
  String accountsScreenAccountCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count Akun', one: '1 Akun');
    return '$_temp0';
  }

  @override
  String get walletNameTitle => 'Nama Wallet';

  @override
  String get walletNameSubtitle =>
      'Memberi nama wallet memudahkan Anda membedakan akun-akunnya. Setiap wallet memiliki akun terenkripsi sendiri.';

  @override
  String get walletNameHint => 'Masukkan nama untuk wallet Anda';

  @override
  String get addAccountMenuTitle => 'Tambah Akun';

  @override
  String get addAccountMenuCreateTitle => 'Tambah Akun Transparan';

  @override
  String get addAccountMenuCreateSubtitle => 'Tambahkan akun publik lainnya';

  @override
  String get addAccountMenuMoreTitle => 'Lanjutan';

  @override
  String get addAccountMenuImportKeystoneTitle => 'Tambah Cold Wallet';

  @override
  String get addAccountMenuImportKeystoneSubtitle => 'Penandatanganan air-gap melalui kode QR';

  @override
  String get addAccountMenuImportTitle => 'Impor Akun';

  @override
  String get addAccountMenuImportSubtitle => 'Pulihkan dari seed phrase';

  @override
  String get addAccountMenuMultisigTitle => 'Buat Akun Multisig';

  @override
  String get addAccountMenuMultisigSubtitle => 'Siapkan alamat bersama dengan beberapa penandatangan';

  @override
  String get addAccountMenuDiscoverMultisigTitle => 'Tambah Akun Multisig';

  @override
  String get addAccountMenuDiscoverMultisigSubtitle => 'Cari multisig di mana akun Anda adalah penandatangan';

  @override
  String get multisigTag => 'MULTISIG';

  @override
  String get multisigProposeTitle => 'Ajukan';

  @override
  String get multisigAddTitle => 'Buat Multisig';

  @override
  String get multisigDiscoverTitle => 'Temukan Multisig';

  @override
  String get multisigCreateSubtitle =>
      'Berikan nama multisig yang mudah Anda kenali. Anda bisa mengubahnya kapan saja.';

  @override
  String get multisigCreateButton => 'Buat';

  @override
  String get multisigCreateCreatingButton => 'Membuat';

  @override
  String multisigCreateDefaultName(int number) {
    return 'Multisig $number';
  }

  @override
  String get multisigCreateErrorCouldNotCreate => 'Gagal membuat multisig.';

  @override
  String get multisigCreateReadyToast => 'Multisig ditambahkan ke akun Anda.';

  @override
  String get multisigCreateAlreadyExists => 'Multisig dengan alamat ini sudah ada on-chain.';

  @override
  String get multisigCreateInsufficientBalance => 'Saldo tidak cukup untuk biaya pembuatan multisig.';

  @override
  String get multisigCreateTimeoutToast =>
      'Pembuatan multisig membutuhkan waktu lebih lama. Periksa chain atau coba lagi.';

  @override
  String get multisigCreateNotSavedToast =>
      'Multisig Anda telah dibuat, tetapi tidak dapat disimpan di perangkat ini. Mulai ulang aplikasi untuk menambahkannya.';

  @override
  String get multisigCreateAuthReason => 'Autentikasi untuk membuat multisig ini';

  @override
  String get multisigCreateSignersLabel => 'PENANDATANGAN';

  @override
  String get multisigCreateSignersSubtitle => 'Tambahkan setidaknya satu penandatangan selain diri Anda.';

  @override
  String get multisigCreateAddSignerHint => 'Alamat penandatangan';

  @override
  String get multisigCreateAddSignerButton => 'Tambah Penandatangan';

  @override
  String get multisigCreateDuplicateSigner => 'Penandatangan ini sudah ada dalam daftar.';

  @override
  String get multisigCreateInvalidSigner => 'Masukkan alamat penandatangan yang valid.';

  @override
  String get multisigCreateSignerIsMultisig =>
      'Alamat ini adalah akun multisig. Multisig tidak dapat menandatangani, sehingga penandatangan ini tidak dapat menyetujui di dompet ini. Jika anggota lainnya tidak dapat memenuhi ambang batas, dana di multisig itu mungkin perlu dipulihkan melalui CLI.';

  @override
  String get multisigCreateThresholdLabel => 'AMBANG BATAS';

  @override
  String multisigCreateThresholdValue(int count, int total) {
    return '$count dari $total';
  }

  @override
  String get multisigCreatePredictedAddressLabel => 'ALAMAT MULTISIG';

  @override
  String get multisigCreatePredictedAddressPlaceholder => 'Tambahkan penandatangan untuk melihat alamat';

  @override
  String get multisigDone => 'Selesai';

  @override
  String get multisigAddDiscoveredTitle => 'Ditemukan untuk Anda';

  @override
  String get multisigAddDiscoveredSubtitle => 'Multisig di chain di mana salah satu akun Anda adalah penandatangan';

  @override
  String get multisigAddButton => 'Tambah';

  @override
  String get multisigAddedButton => 'Ditambahkan';

  @override
  String get multisigAddNoneFound => 'Tidak ada multisig ditemukan.';

  @override
  String multisigAddDiscoverFailed(String error) {
    return 'Tidak dapat menemukan multisig: $error';
  }

  @override
  String multisigAddFailed(String error) {
    return 'Tidak dapat menambahkan multisig: $error';
  }

  @override
  String get multisigOpenProposals => 'Proposal Terbuka';

  @override
  String get multisigPastProposals => 'Proposal Sebelumnya';

  @override
  String get multisigNoOpenProposals => 'Tidak ada proposal terbuka.';

  @override
  String get multisigNoPastProposals => 'Tidak ada proposal sebelumnya.';

  @override
  String multisigLoadFailed(String error) {
    return 'Gagal memuat: $error';
  }

  @override
  String multisigProposalToAddress(String address) {
    return 'ke $address';
  }

  @override
  String get multisigProposalCallLoading => 'Membaca usulan dari rantai…';

  @override
  String get multisigProposalCallUnavailable =>
      'Tidak dapat membaca usulan ini dari rantai, jadi tidak ada yang bisa disetujui. Coba lagi setelah Anda kembali online.';

  @override
  String get multisigProposalStateUnreadNote =>
      'Tidak dapat memeriksa keadaan usulan ini sekarang, jadi belum ada yang bisa dilakukan di sini. Coba lagi setelah Anda kembali online.';

  @override
  String get multisigProposalInvalid => 'Proposal tidak valid';

  @override
  String get multisigStatusApproved => 'DITANDATANGANI';

  @override
  String get multisigStatusProposed => 'DIAJUKAN';

  @override
  String get multisigStatusExpired => 'KEDALUWARSA';

  @override
  String get multisigStatusCancelled => 'DIBATALKAN';

  @override
  String get multisigProposeSelectRecipientTo => 'Transfer ke';

  @override
  String multisigProposeSearchHint(String symbol) {
    return 'Masukkan Alamat $symbol';
  }

  @override
  String get multisigProposeAmountToLabel => 'TRANSFER KE';

  @override
  String get multisigProposeDepositLabel => 'Deposit:';

  @override
  String get multisigProposeCreationFeeLabel => 'Biaya Proposal:';

  @override
  String get multisigProposeDepositRefundableNote => 'dapat dikembalikan';

  @override
  String get multisigProposeMemberTotalLabel => 'TOTAL DARI AKUN ANDA';

  @override
  String get multisigProposeFeeLabel => 'Biaya Proposal:';

  @override
  String get multisigProposeFeeFetchFailed => 'Tidak dapat memperkirakan biaya';

  @override
  String get multisigProposeFeePayerBalanceLabel => 'Saldo Anda:';

  @override
  String get multisigProposeFeePayerInsufficient => 'Saldo Tidak Cukup untuk Biaya';

  @override
  String get multisigProposeProposerLabel => 'PENGUSUL';

  @override
  String get multisigProposeReviewButton => 'Tinjau transfer';

  @override
  String get multisigProposeReviewProposing => 'TRANSFER YANG DIAJUKAN';

  @override
  String multisigProposeReviewFromName(String name) {
    return 'dari $name';
  }

  @override
  String get multisigProposeThresholdLabel => 'AMBANG';

  @override
  String get multisigProposeExpiresLabel => 'KEDALUWARSA';

  @override
  String multisigExpiresBlockOnly(int block) {
    return 'Blok $block';
  }

  @override
  String get multisigProposeFeeRowLabel => 'BIAYA PROPOSAL';

  @override
  String get multisigProposeCreateButton => 'Kirim proposal';

  @override
  String get multisigProposeAuthReason => 'Autentikasi untuk mengajukan transaksi';

  @override
  String get multisigProposeAuthRequired => 'Autentikasi diperlukan';

  @override
  String get multisigProposeSubmitFailed => 'Gagal membuat proposal';

  @override
  String get multisigProposeTimeoutToast =>
      'Konfirmasi proposal membutuhkan waktu lebih lama. Periksa chain atau coba lagi.';

  @override
  String get multisigProposeDoneHeadline => 'Proposal transfer terkirim';

  @override
  String get multisigProposeDoneSubline => 'Co-signer harus menyetujui sebelum transfer dapat dieksekusi.';

  @override
  String multisigProposeDoneToChecksum(String checksum) {
    return 'ke $checksum';
  }

  @override
  String multisigSignaturesCount(int current, int threshold) {
    return 'Tanda tangan: $current/$threshold';
  }

  @override
  String get multisigProposalTitle => 'Proposal';

  @override
  String multisigProposalLoadFailed(String error) {
    return 'Gagal: $error';
  }

  @override
  String get multisigProposalNotFound => 'Proposal tidak ditemukan.';

  @override
  String get multisigProposalSignButton => 'Tanda Tangan';

  @override
  String get multisigProposalSigningSoonNote => 'Penandatanganan akan segera tersedia.';

  @override
  String get multisigProposalApprovingLabel => 'Menyetujui…';

  @override
  String get multisigProposalApprovingNote => 'Persetujuan Anda sedang dikonfirmasi di chain.';

  @override
  String get multisigApproveUnavailableNote => 'Proposal ini tidak dapat disetujui lagi.';

  @override
  String get multisigProposalExpiredNote => 'Proposal ini sudah kedaluwarsa.';

  @override
  String get multisigNoSignerHereNote => 'Tidak ada penanda tangan multisig ini di dompet ini.';

  @override
  String get multisigViewOnlyTitle => 'Hanya lihat';

  @override
  String get multisigViewOnlyBody =>
      'Tidak ada akun di aplikasi ini yang dapat menandatangani untuk multisig ini. Tambahkan salah satu akun penanda tangannya untuk mengajukan transfer.';

  @override
  String get multisigCancelWaitsNote =>
      'Pembatalan menunggu hingga persetujuan yang dikirim dari perangkat ini terkonfirmasi.';

  @override
  String get activityTxApproving => 'Menyetujui…';

  @override
  String get activityTxCancelling => 'Membatalkan…';

  @override
  String get multisigApprovalTimeoutToast =>
      'Konfirmasi persetujuan membutuhkan waktu lebih lama. Periksa chain atau coba lagi.';

  @override
  String get multisigProposalAlreadySignedNote => 'Anda sudah menandatangani proposal ini.';

  @override
  String get multisigProposalAlreadyExecutedNote => 'Proposal ini sudah dieksekusi.';

  @override
  String get multisigProposalAlreadyCancelledNote => 'Proposal ini sudah dibatalkan.';

  @override
  String get multisigProposalProposerLabel => 'PENGAJU';

  @override
  String get multisigProposalStatusLabel => 'STATUS';

  @override
  String get multisigProposalDepositLabel => 'DEPOSIT';

  @override
  String get multisigStatusActive => 'AKTIF';

  @override
  String get multisigStatusExecuted => 'DIEKSEKUSI';

  @override
  String get multisigStatusRemoved => 'DIHAPUS';

  @override
  String get multisigStatusUnknown => 'TIDAK DIKENAL';

  @override
  String get activityTxProposal => 'Proposal';

  @override
  String get activityTxProposing => 'Mengajukan';

  @override
  String get activityTxProposalCreated => 'Proposal dibuat';

  @override
  String get activityTxProposalApproved => 'Proposal disetujui';

  @override
  String get activityTxProposalExecuted => 'Proposal dieksekusi';

  @override
  String get activityTxProposalCancelled => 'Proposal dibatalkan';

  @override
  String get activityTxProposalRemoved => 'Proposal dihapus';

  @override
  String get multisigApproveButton => 'Setujui';

  @override
  String get multisigAlreadyApproved => 'Sudah Ditandatangani';

  @override
  String get multisigSignerPickerTitle => 'Pilih akun';

  @override
  String get multisigSignerPickerBody =>
      'Beberapa akun di perangkat ini dapat menandatangani. Pilih akun mana yang akan digunakan untuk menyetujui.';

  @override
  String get multisigCancelProposalButton => 'Batalkan Proposal';

  @override
  String get multisigProposalExpiresLabel => 'KEDALUWARSA';

  @override
  String get multisigProposalAtLabel => 'PADA';

  @override
  String get multisigProposalThresholdLabel => 'AMBANG';

  @override
  String get multisigProposalApprovalsLabel => 'PERSETUJUAN';

  @override
  String get multisigProposalFeeRowLabel => 'BIAYA PROPOSAL';

  @override
  String get multisigProposalSignersLabel => 'PENANDATANGAN';

  @override
  String get multisigYouLabel => 'ANDA';

  @override
  String get multisigSignerCreatorLabel => 'PEMBUAT';

  @override
  String get multisigAccountMenuDetails => 'Detail multisig';

  @override
  String get multisigAccountMenuDetailsTitle => 'Detail multisig';

  @override
  String get multisigAccountMenuDetailsThresholdHint =>
      'Jumlah persetujuan penandatangan yang diperlukan untuk mengeksekusi proposal.';

  @override
  String multisigThresholdOf(int count, int total) {
    return '$count dari $total';
  }

  @override
  String multisigApprovalsOf(int count, int threshold) {
    return '$count dari $threshold';
  }

  @override
  String get multisigApproveConfirmTitle => 'Apakah Anda yakin?';

  @override
  String get multisigApproveConfirmBody => 'Anda akan menyetujui transfer sebesar';

  @override
  String multisigApproveConfirmTo(String address) {
    return 'ke $address';
  }

  @override
  String get multisigApproveConfirmYes => 'Ya, Setujui';

  @override
  String get multisigApproveConfirmNo => 'Tidak, Kembali';

  @override
  String get multisigApproveAuthReason => 'Autentikasi untuk menyetujui';

  @override
  String get multisigAuthRequired => 'Autentikasi diperlukan';

  @override
  String get multisigApproveFailed => 'Gagal menyetujui';

  @override
  String get multisigExecuteButton => 'Eksekusi';

  @override
  String get multisigExecuteConfirmTitle => 'Apakah Anda yakin?';

  @override
  String get multisigExecuteConfirmBody => 'Anda akan mengeksekusi transfer sebesar';

  @override
  String get multisigExecuteConfirmYes => 'Ya, Eksekusi';

  @override
  String get multisigExecuteAuthReason => 'Autentikasi untuk mengeksekusi';

  @override
  String get multisigExecuteFailed => 'Gagal mengeksekusi';

  @override
  String get multisigExecuteUnavailableNote => 'Proposal ini tidak dapat dieksekusi lagi.';

  @override
  String get multisigProposalExecutingLabel => 'Mengeksekusi…';

  @override
  String get multisigProposalExecutingNote => 'Eksekusi Anda sedang dikonfirmasi di chain.';

  @override
  String get activityTxExecuting => 'Mengeksekusi…';

  @override
  String get multisigExecutionTimeoutToast =>
      'Konfirmasi eksekusi membutuhkan waktu lebih lama. Periksa chain atau coba lagi.';

  @override
  String get multisigExecutedByOtherToast => 'Proposal telah dieksekusi oleh penandatangan lain.';

  @override
  String get multisigFeeEstimateUnavailable => 'Estimasi biaya jaringan tidak tersedia.';

  @override
  String get multisigCancelConfirmTitle => 'Batalkan Proposal?';

  @override
  String get multisigCancelConfirmBody =>
      'Pembatalan mengembalikan deposit proposal Anda. Penandatangan lain tidak dapat lagi menyetujui.';

  @override
  String get multisigCancelConfirmYes => 'Ya, Batalkan Proposal';

  @override
  String get multisigCancelConfirmKeep => 'Pertahankan Proposal';

  @override
  String get multisigCancelAuthReason => 'Autentikasi untuk membatalkan';

  @override
  String get multisigCancelFailed => 'Gagal membatalkan';

  @override
  String get multisigProposalCancellingLabel => 'Membatalkan…';

  @override
  String get multisigProposalCancellingNote => 'Pembatalan Anda sedang dikonfirmasi di chain.';

  @override
  String get multisigCancelTimeoutToast =>
      'Konfirmasi pembatalan membutuhkan waktu lebih lama. Periksa chain atau coba lagi.';

  @override
  String get multisigApproveTitle => 'Setujui';

  @override
  String get multisigApproveDoneExecuted => 'Proposal dieksekusi';

  @override
  String get multisigApproveDoneRecorded => 'Persetujuan dicatat';

  @override
  String get multisigApproveDoneExecutedSubline => 'Ambang tercapai — transfer dikirim.';

  @override
  String get multisigApproveDoneRecordedSubline => 'Menunggu co-signer lainnya.';

  @override
  String get createAccountAppBarTitle => 'Nama Akun';

  @override
  String get createAccountSubtitle => 'Berikan nama yang mudah Anda kenali. Anda bisa mengubahnya kapan saja.';

  @override
  String get createAccountButton => 'Buat';

  @override
  String get createAccountErrorCouldNotAdd => 'Gagal menambahkan akun.';

  @override
  String get createAccountEncryptedDefaultName => 'Akun Terenkripsi';

  @override
  String createAccountDefaultName(int number) {
    return 'Akun $number';
  }

  @override
  String get editAccountAppBarTitle => 'Nama Akun';

  @override
  String get editAccountDone => 'Selesai';

  @override
  String get editAccountNameEmpty => 'Nama akun tidak boleh kosong';

  @override
  String get editAccountRenameFailed => 'Gagal mengganti nama akun.';

  @override
  String get accountMenuTitle => 'Akun';

  @override
  String get accountMenuAccountName => 'Nama Akun';

  @override
  String get accountMenuAddressDetails => 'Detail Alamat';

  @override
  String get accountMenuInnerHash => 'Inner Hash';

  @override
  String get accountMenuShowRecoveryPhrase => 'Tampilkan Seed Phrase';

  @override
  String get accountMenuShowAddress => 'Tampilkan alamat';

  @override
  String get accountMenuRename => 'Ganti nama';

  @override
  String get accountMenuDisconnectAccount => 'Putuskan akun';

  @override
  String get accountMenuNotFound => 'Akun tidak ditemukan';

  @override
  String get accountMenuDone => 'Selesai';

  @override
  String get accountMenuDisconnect => 'Putuskan';

  @override
  String get accountMenuDisconnectHardwareTitle => 'Putuskan cold wallet?';

  @override
  String accountMenuDisconnectHardwareMessage(String name) {
    return 'Ini menghentikan pelacakan \"$name\" di perangkat ini. Cold wallet Anda tetap menyimpan akun, jadi Anda dapat menghubungkannya kembali kapan saja.';
  }

  @override
  String get accountMenuDisconnectMultisigTitle => 'Putuskan multisig?';

  @override
  String accountMenuDisconnectMultisigMessage(String name) {
    return 'Ini menghentikan pelacakan \"$name\" di perangkat ini. Multisig tetap ada di on-chain, jadi Anda dapat menambahkannya kembali kapan saja.';
  }

  @override
  String get accountMenuDisconnectError => 'Tidak dapat memutuskan. Silakan coba lagi.';

  @override
  String get accountMenuDisconnectAccountTitle => 'Putuskan akun?';

  @override
  String accountMenuDisconnectAccountMessage(String name) {
    return 'Ini menghentikan pelacakan \"$name\" di perangkat ini. Seed phrase Anda tetap tersimpan, jadi Anda dapat memulihkannya nanti.';
  }

  @override
  String accountMenuDisconnectWalletTitle(int number) {
    return 'Putuskan Dompet $number?';
  }

  @override
  String accountMenuDisconnectWalletMessage(String name, int number) {
    return '\"$name\" adalah akun terakhir di Dompet $number. Memutuskannya akan menghapus seluruh dompet dari perangkat ini.';
  }

  @override
  String get accountMenuDisconnectWalletConfirm => 'Putuskan Dompet';

  @override
  String get accountMenuDeleteWalletTitle => 'Apakah Anda yakin?';

  @override
  String accountMenuDeleteWalletMessage(int number) {
    return 'Seed phrase Dompet $number akan dihapus permanen dari perangkat ini. Pastikan sudah dicadangkan — ini tidak dapat dibatalkan.';
  }

  @override
  String get accountMenuDeleteWalletConfirm => 'Hapus Dompet';

  @override
  String get accountDetailsTitle => 'Detail Alamat';

  @override
  String get innerHashTitle => 'Inner Hash';

  @override
  String get innerHashLabel => 'INNER HASH';

  @override
  String get innerHashCopied => 'Inner hash disalin';

  @override
  String get innerHashLoadError => 'Gagal memuat inner hash';

  @override
  String get addKeystoneAppBarTitle => 'Tambah Cold Wallet';

  @override
  String get addKeystoneIntroTitle => 'Cold Wallet';

  @override
  String get addKeystoneIntroSubtitle =>
      'Dompet air-gapped yang terhubung ke aplikasi ini hanya melalui kode QR. Kunci tidak pernah meninggalkan perangkat.';

  @override
  String get addKeystoneConnectButton => 'Hubungkan Cold Wallet';

  @override
  String get addKeystoneConnectTitle => 'Hubungkan Cold Wallet';

  @override
  String get addKeystoneConnectSubtitle => 'Pindai kode QR perangkat Anda untuk menghubungkan.';

  @override
  String get addKeystoneOnYourKeystone => 'DI COLD WALLET ANDA';

  @override
  String get addKeystoneStepUnlock => 'Buka kunci cold wallet Anda';

  @override
  String get addKeystoneStepSelectQuantus => 'Tampilkan kode QR akun Anda';

  @override
  String get addKeystoneReadyToScan => 'Siap Memindai';

  @override
  String get invalidAddress => 'Alamat tidak valid';

  @override
  String get sendTitle => 'Kirim';

  @override
  String get sendPayTitle => 'Bayar';

  @override
  String get sendEnterAddress => 'Masukkan Alamat';

  @override
  String get sendSelectRecipientSendTo => 'Kirim Ke';

  @override
  String sendSelectRecipientSearchHint(String symbol) {
    return 'Masukkan Alamat $symbol';
  }

  @override
  String get sendSelectRecipientScanTitle => 'Pindai kode QR';

  @override
  String sendSelectRecipientScanSubtitle(String symbol) {
    return 'Ketuk untuk memindai Alamat $symbol';
  }

  @override
  String get sendSelectRecipientRecents => 'Terbaru';

  @override
  String get sendSelectRecipientContinue => 'Lanjutkan';

  @override
  String get sendInputAmountSendTo => 'KIRIM KE';

  @override
  String get sendInputAmountAvailableBalance => 'Saldo Tersedia:';

  @override
  String get sendInputAmountPending => 'Tertunda:';

  @override
  String get sendInputAmountNetworkFee => 'Biaya Transaksi:';

  @override
  String get sendInputAmountMax => 'Maks';

  @override
  String get sendInputAmountInvalidAmount => 'Masukkan jumlah yang valid';

  @override
  String get sendReviewSending => 'MENGIRIM';

  @override
  String get sendReviewTo => 'KE';

  @override
  String get sendReviewAmount => 'JUMLAH';

  @override
  String get sendReviewNetworkFee => 'BIAYA JARINGAN';

  @override
  String get sendReviewYouPay => 'ANDA BAYAR';

  @override
  String get sendReviewConfirm => 'Konfirmasi';

  @override
  String get sendReviewAuthReason => 'Autentikasi untuk mengonfirmasi transaksi';

  @override
  String get sendReviewAuthRequired => 'Autentikasi diperlukan untuk mengirim';

  @override
  String get sendReviewSubmitFailed => 'Gagal mengirim transaksi';

  @override
  String get sendRegularAccountRequired => 'Beralih ke akun reguler untuk mengirim';

  @override
  String sendTxSubmittedHeadlinePaid(String amount, String symbol) {
    return '$amount $symbol dibayar';
  }

  @override
  String sendTxSubmittedHeadlineSent(String amount, String symbol) {
    return '$amount $symbol terkirim';
  }

  @override
  String get sendTxSubmittedOnItsWay => 'Sedang dalam perjalanan';

  @override
  String get sendTxSubmittedToLabel => 'Ke';

  @override
  String get sendTxSubmittedDone => 'Selesai';

  @override
  String get keystoneSignScreenTitle => 'Tanda Tangani dengan Cold Wallet';

  @override
  String keystoneSignStep(int current, int total) {
    return 'LANGKAH $current/$total';
  }

  @override
  String get keystoneSignTitle => 'Pindai dengan cold wallet Anda';

  @override
  String get keystoneSignInstruction => 'Buka cold wallet Anda dan pindai kode QR ini untuk memuat transaksi.';

  @override
  String get keystoneSignActionLabel => 'TINDAKAN';

  @override
  String get keystoneSignCreateMultisig => 'Buat multisig';

  @override
  String get keystoneSignEntireBalance => 'Seluruh saldo yang dapat ditransfer';

  @override
  String get keystoneSignYouAreSigning => 'ANDA MENANDATANGANI';

  @override
  String get keystoneSignNext => 'Lanjut ke Tanda Tangan';

  @override
  String get keystoneSignCancel => 'Batalkan Transaksi';

  @override
  String get keystoneSignError => 'Gagal menyiapkan transaksi. Silakan coba lagi.';

  @override
  String get keystoneVerifyTitle => 'Periksa Layar Cold Wallet Anda';

  @override
  String get keystoneVerifyInstruction =>
      'Sebelum menyetujui di cold wallet Anda, pastikan layarnya menampilkan persis ini:';

  @override
  String get keystoneVerifyWarning =>
      'Jika jumlah atau alamat di layar cold wallet Anda berbeda dari yang ditampilkan di sini, tolak transaksi di perangkat Anda.';

  @override
  String get keystoneVerifyMismatch => 'Tidak cocok';

  @override
  String get keystoneScanTitle => 'Pindai tanda tangan';

  @override
  String get keystoneScanInstruction =>
      'Cold wallet Anda sekarang menampilkan QR animasi. Arahkan ponsel Anda ke sana, ini memerlukan beberapa saat.';

  @override
  String get keystoneScanReceiving => 'MENERIMA TANDA TANGAN';

  @override
  String get keystoneScanSubmitting => 'Mengirim transaksi...';

  @override
  String get keystoneScanError => 'Tidak dapat membaca tanda tangan. Silakan coba lagi.';

  @override
  String get keystoneScanExpired =>
      'Transaksi kedaluwarsa sebelum sempat dikirim. Kembali dan pindai kode QR baru dengan perangkat Anda.';

  @override
  String get keystoneRejectTitle => 'Jangan setujui transaksi ini';

  @override
  String get keystoneRejectStep1Title => 'Tolak transaksi di cold wallet Anda.';

  @override
  String get keystoneRejectStep1Body => 'Tidak ada yang ditandatangani atau dikirim sampai Anda menyetujuinya di sana.';

  @override
  String get keystoneRejectStep2Title => 'Jangan coba lagi dari ponsel ini.';

  @override
  String get keystoneRejectStep2Body =>
      'Jika ponsel ini disusupi, mencoba ulang akan memberikan penyerang kesempatan lain.';

  @override
  String get keystoneRejectStep3Title => 'Dana Anda aman di cold wallet.';

  @override
  String get keystoneRejectStep3Body =>
      'Kunci tidak pernah meninggalkan perangkat. Pindah ke ponsel tepercaya sebelum mengirim lagi.';

  @override
  String get keystoneRejectConfirm => 'Saya sudah menolaknya di cold wallet';

  @override
  String get sendLogicCantSelfTransfer => 'Tidak Bisa Transfer ke Diri Sendiri';

  @override
  String get sendLogicEnterAmount => 'Masukkan Jumlah';

  @override
  String get sendLogicInvalidAmount => 'Jumlah Tidak Valid';

  @override
  String sendLogicBelowMinimum(String amount, String tokenSymbol) {
    return 'Minimum $amount $tokenSymbol';
  }

  @override
  String get sendLogicInsufficientBalance => 'Saldo Tidak Cukup';

  @override
  String get sendLogicReviewSend => 'Tinjau Pengiriman';

  @override
  String get activityTitle => 'Aktivitas';

  @override
  String activityError(String error) {
    return 'Gagal: $error';
  }

  @override
  String get activityNoAccount => 'Tidak ada akun';

  @override
  String get activityEmpty => 'Belum ada transaksi';

  @override
  String get activityFilterAll => 'Semua';

  @override
  String get activityFilterSend => 'Kirim';

  @override
  String get activityFilterReceive => 'Terima';

  @override
  String get activityDateToday => 'Hari Ini';

  @override
  String get activityDateYesterday => 'Kemarin';

  @override
  String get activityTxSending => 'Mengirim';

  @override
  String get activityTxReceiving => 'Menerima';

  @override
  String get activityTxPending => 'Tertunda';

  @override
  String get activityTxSent => 'Terkirim';

  @override
  String get activityTxReceived => 'Diterima';

  @override
  String get activityTxPrivatelySending => 'Mengirim Secara Privat';

  @override
  String get activityTxPrivatelyReceiving => 'Menerima Secara Privat';

  @override
  String get activityTxPrivateSent => 'Terkirim Privat';

  @override
  String get activityTxPrivateReceived => 'Diterima Privat';

  @override
  String get activityTxMultisigCreated => 'Multisig dibuat';

  @override
  String get activityTxMultisigCreating => 'Membuat multisig';

  @override
  String get activityTxMultisigLabel => 'Multisig';

  @override
  String get activityTxTo => 'Ke';

  @override
  String get activityTxFrom => 'Dari';

  @override
  String get activityTxAggregatedBatch => 'Batch teragregasi';

  @override
  String get activityDetailAggregatedBatch => 'Batch teragregasi, penerima tidak tercatat';

  @override
  String get activityTxTimeNow => 'sekarang';

  @override
  String activityTxTimeMinutesAgo(int minutes) {
    return '${minutes}m lalu';
  }

  @override
  String activityTxTimeHoursAgo(int hours) {
    return '${hours}j lalu';
  }

  @override
  String activityTxTimeDaysAgo(int days) {
    return '${days}h lalu';
  }

  @override
  String activityTxTimeRemaining(String days, String hours, String minutes) {
    return '${days}h:${hours}j:${minutes}m';
  }

  @override
  String get activityDetailTitleSending => 'Mengirim';

  @override
  String get activityDetailTitleScheduled => 'Terjadwal';

  @override
  String get activityDetailTitleReceiving => 'Menerima';

  @override
  String get activityDetailTitleSent => 'Terkirim';

  @override
  String get activityDetailTitleReceived => 'Diterima';

  @override
  String get activityDetailTitlePrivatelySending => 'Mengirim Secara Privat';

  @override
  String get activityDetailTitlePrivatelyReceiving => 'Menerima Secara Privat';

  @override
  String get activityDetailTitlePrivateSent => 'Terkirim Privat';

  @override
  String get activityDetailTitlePrivateReceived => 'Diterima Privat';

  @override
  String get activityDetailTitleMultisigCreated => 'Multisig dibuat';

  @override
  String get activityDetailTitleMultisigCreating => 'Membuat multisig';

  @override
  String get activityDetailTitleProposalCreated => 'Proposal dibuat';

  @override
  String get activityDetailTitleProposalApproved => 'Proposal disetujui';

  @override
  String get activityDetailTitleProposalExecuted => 'Proposal dieksekusi';

  @override
  String get activityDetailTitleProposalCancelled => 'Proposal dibatalkan';

  @override
  String get activityDetailTitleCancelling => 'Membatalkan proposal';

  @override
  String get activityDetailTitleApproving => 'Menyetujui proposal';

  @override
  String get activityDetailTitleExecuting => 'Mengeksekusi proposal';

  @override
  String get activityDetailTitleProposing => 'Mengajukan';

  @override
  String get activityDetailProposalTransferAmount => 'JUMLAH TRANSFER';

  @override
  String get activityDetailStatusInProcess => 'Diproses';

  @override
  String get activityDetailStatusScheduled => 'Terjadwal';

  @override
  String get activityDetailStatusCompleted => 'Selesai';

  @override
  String get activityDetailStatus => 'STATUS';

  @override
  String get activityDetailTo => 'KE';

  @override
  String get activityDetailFrom => 'DARI';

  @override
  String get activitySenderEncrypted => 'Terenkripsi';

  @override
  String get activitySenderMiningReward => 'Hadiah penambangan';

  @override
  String get activityDetailDate => 'TANGGAL';

  @override
  String get activityDetailNetworkFee => 'BIAYA JARINGAN';

  @override
  String get activityDetailWormholeDetails => 'Detail wormhole';

  @override
  String wormholeDetailsBatch(int index, int count) {
    return 'Batch $index dari $count';
  }

  @override
  String get wormholeDetailsSent => 'TERKIRIM';

  @override
  String get wormholeDetailsChange => 'KEMBALIAN';

  @override
  String get wormholeDetailsInputs => 'INPUT';

  @override
  String get activityDetailTxHash => 'HASH TX';

  @override
  String get activityDetailTxHashCopied => 'Hash transaksi disalin ke papan klip';

  @override
  String get activityDetailViewExplorer => 'Lihat di Explorer ↗';

  @override
  String get activityDetailMultisigAddress => 'ALAMAT MULTISIG';

  @override
  String get activityDetailMultisigThreshold => 'AMBANG';

  @override
  String activityDetailMultisigThresholdValue(int threshold, int total) {
    return '$threshold dari $total';
  }

  @override
  String get activityDetailMultisigSignerCount => 'PENANDATANGAN';

  @override
  String get activityDetailMultisigCreator => 'PEMBUAT';

  @override
  String get activityDetailMultisigCreationFee => 'BIAYA PALLET';

  @override
  String get activityDetailMultisigDeposit => 'DEPOSIT TERSIMPAN';

  @override
  String get activityDetailMultisigFeePaidByCreator => 'Dibayar oleh pembuat';

  @override
  String get receiveTitle => 'Terima';

  @override
  String get receiveCopy => 'Salin';

  @override
  String receiveErrorLoadingAccount(String error) {
    return 'Gagal memuat data akun: $error';
  }

  @override
  String get receiveCopiedMessage => 'Alamat disalin ke clipboard';

  @override
  String get receiveYourAddressLabel => 'ALAMAT ANDA';

  @override
  String get receiveCopyAddress => 'Salin Alamat';

  @override
  String get receiveCheckphraseFootnote => 'Minta pengirim mengonfirmasi bahwa frasa ini sesuai dengan alamat Anda.';

  @override
  String get settingsTitle => 'Pengaturan';

  @override
  String get settingsWalletTitle => 'Dompet';

  @override
  String get settingsWalletSubtitle => 'Seed Phrase, Reset Dompet';

  @override
  String get settingsPreferencesTitle => 'Preferensi';

  @override
  String get settingsPreferencesSubtitle => 'Bahasa, notifikasi';

  @override
  String get settingsAccountTypeTitle => 'Tambah Akun';

  @override
  String get settingsAccountTypeSubtitle => 'Kelola akun Anda';

  @override
  String get settingsHelpTitle => 'Bantuan & Dukungan';

  @override
  String get settingsHelpSubtitle => 'Hubungi tim';

  @override
  String get settingsAboutTitle => 'Tentang Quantus';

  @override
  String settingsAboutHubSubtitle(String version, String build) {
    return 'Versi $version ($build)';
  }

  @override
  String get settingsWalletRecoveryPhrase => 'Seed Phrase';

  @override
  String get settingsWalletRecoveryPhraseSubtitle => 'Lihat seed phrase Anda';

  @override
  String get settingsWalletReset => 'Reset Dompet';

  @override
  String get settingsWalletResetSubtitle => 'Menghapus semua data dari perangkat ini';

  @override
  String get settingsWalletNoWalletsFound => 'Tidak ada dompet ditemukan';

  @override
  String get settingsWalletFailedToLoad => 'Gagal memuat dompet';

  @override
  String get settingsSelectWalletTitle => 'Pilih Dompet';

  @override
  String get settingsSelectWalletNoWallets => 'Tidak ada dompet ditemukan';

  @override
  String settingsSelectWalletItem(int number) {
    return 'Dompet $number';
  }

  @override
  String get settingsRecoveryConfirmAuthReason => 'Autentikasi untuk melihat seed phrase';

  @override
  String get settingsRecoveryConfirmAuthRequired => 'Autentikasi diperlukan untuk melihat seed phrase';

  @override
  String get settingsRecoveryPhraseTitle => 'Seed Phrase';

  @override
  String get settingsRecoveryPhraseDone => 'Selesai';

  @override
  String get settingsRecoveryAlreadyBackedUp => 'Saya sudah mencadangkannya';

  @override
  String get settingsResetTitle => 'Reset Dompet';

  @override
  String get settingsResetAuthReason => 'Autentikasi untuk mereset dompet';

  @override
  String settingsResetFailed(String error) {
    return 'Gagal mereset dompet: $error';
  }

  @override
  String get settingsResetAuthRequired => 'Autentikasi diperlukan untuk mereset dompet';

  @override
  String get settingsResetCautionHeadline => 'Ini akan menghapus\ndompet Anda';

  @override
  String get settingsResetCautionBullet1 => 'Semua data dompet akan dihapus permanen dari perangkat ini';

  @override
  String get settingsResetCautionBullet2 =>
      'Dana Anda tetap di blockchain tetapi hanya seed phrase yang dapat memulihkan akses';

  @override
  String get settingsResetCautionBullet3 => 'Tanpa seed phrase, dana Anda hilang selamanya';

  @override
  String get settingsResetCautionCheckbox => 'Saya sudah mencadangkan seed phrase saya';

  @override
  String get settingsPreferencesCurrency => 'Mata Uang';

  @override
  String get settingsPreferencesCurrencySubtitle => 'Preferensi tampilan fiat';

  @override
  String get settingsPreferencesLanguage => 'Bahasa';

  @override
  String get settingsPreferencesLanguageSubtitle => 'Bahasa tampilan aplikasi';

  @override
  String get settingsPreferencesNotifications => 'Notifikasi';

  @override
  String get settingsPreferencesNotificationsSubtitle => 'Peringatan transaksi dan dompet';

  @override
  String get settingsCurrencyTitle => 'Mata Uang';

  @override
  String get settingsCurrencySearchHint => 'Cari';

  @override
  String get settingsCurrencyNoMatch => 'Tidak ada mata uang yang cocok dengan pencarian Anda';

  @override
  String settingsCurrencyError(String error) {
    return 'Gagal memilih mata uang: $error';
  }

  @override
  String get settingsLanguageTitle => 'Bahasa';

  @override
  String get settingsLanguageSearchHint => 'Cari';

  @override
  String get settingsLanguageNoMatch => 'Tidak ada bahasa yang cocok dengan pencarian Anda';

  @override
  String settingsLanguageError(String error) {
    return 'Gagal memilih bahasa: $error';
  }

  @override
  String get settingsHelpScreenTitle => 'Bantuan & Dukungan';

  @override
  String get settingsHelpTelegram => 'Telegram';

  @override
  String get settingsAboutScreenTitle => 'Tentang';

  @override
  String get settingsAboutIntro =>
      'Quantus adalah blockchain Layer 1 yang diamankan oleh ML-DSA Dilithium-5, standar emas enkripsi tahan kuantum. Dibangun untuk masa depan di mana kriptografi klasik tidak lagi cukup. Kriptografi pasca-kuantum untuk semua orang.';

  @override
  String get settingsAboutTerms => 'Ketentuan Layanan';

  @override
  String get settingsAboutTermsSubtitle => 'quantus.com/terms/';

  @override
  String get settingsAboutPrivacy => 'Kebijakan privasi';

  @override
  String get settingsAboutPrivacySubtitle => 'quantus.com/privacy-policy/';

  @override
  String get settingsAboutWebsite => 'Kunjungi Situs Web';

  @override
  String get settingsAboutWebsiteSubtitle => 'quantus.com';

  @override
  String settingsAboutVersion(String version, String build) {
    return 'Versi $version ($build)';
  }

  @override
  String get swapTitle => 'Tukar';

  @override
  String get swapPoweredBy => 'Didukung Oleh';

  @override
  String get swapFrom => 'Dari';

  @override
  String get swapTo => 'Ke';

  @override
  String get swapExternalWallet => 'Dompet yang Anda kendalikan';

  @override
  String get swapRate => 'Kurs';

  @override
  String swapRateLabel(String fromSymbol, String rate, String toSymbol) {
    return '1 $fromSymbol = $rate $toSymbol';
  }

  @override
  String swapRateEstimateLabel(String fromSymbol, String rate, String toSymbol) {
    return '1 $fromSymbol ≈ $rate $toSymbol';
  }

  @override
  String get swapEstimateNotice => 'Perkiraan pada harga pasar, sebelum biaya.';

  @override
  String get swapSlippageTitle => 'Toleransi slippage';

  @override
  String get swapSlippageBody =>
      'Jika harga bergerak lebih dari ini sebelum swap Anda terisi, dana dikembalikan. Toleransi lebih tinggi lebih sering terisi tetapi hasilnya bisa lebih sedikit.';

  @override
  String get swapSlippageCustom => 'Kustom';

  @override
  String swapSlippageCustomMax(String percent) {
    return 'Toleransi slippage maksimal $percent%';
  }

  @override
  String swapLowSlippageWarning(String percent) {
    return 'Swap dengan toleransi slippage di bawah $percent% sering gagal dan dananya dikembalikan.';
  }

  @override
  String swapBelowMarketWarning(String percent) {
    return 'Setelah dipotong biaya, Anda menerima $percent% lebih sedikit dari nilai pasar yang Anda bayarkan.';
  }

  @override
  String get swapAddRecipientAddress => 'Tambahkan Alamat Penerima';

  @override
  String get swapAddRefundAddress => 'Tambahkan Alamat Refund';

  @override
  String get swapRefundTo => 'Refund ke';

  @override
  String get swapTokenPickerPayWith => 'Bayar dengan';

  @override
  String get swapTokenPickerReceive => 'Terima';

  @override
  String get swapTokenPickerLoadError => 'Gagal memuat token';

  @override
  String get swapTokenPickerSearchHint => 'Cari token atau jaringan';

  @override
  String get swapTokenPickerNoMatch => 'Tidak ada token yang cocok dengan pencarian Anda';

  @override
  String get swapUnavailableTitle => 'Swap tidak tersedia';

  @override
  String get swapDisabledTitle => 'Swap dinonaktifkan';

  @override
  String get swapUnavailableUnreachable => 'NEAR Intents tidak dapat dijangkau.';

  @override
  String get swapReviewListingChanged => 'Ketentuan swap berubah. Tinjau kembali.';

  @override
  String swapPreflightBanner(String symbol, String network) {
    return 'Preflight: $symbol di $network menggantikan QTC. Dana sungguhan berpindah.';
  }

  @override
  String swapQuoteError(String message) {
    return 'Penawaran gagal: $message';
  }

  @override
  String get swapRecipientAddressTitle => 'Alamat Penerima';

  @override
  String get swapRefundAddressTitle => 'Alamat Refund';

  @override
  String swapAddressLabel(String symbol) {
    return 'Alamat $symbol';
  }

  @override
  String swapAddressHint(String network) {
    return 'Alamat $network';
  }

  @override
  String swapRecipientAddressNotice(String symbol) {
    return '$symbol Anda akan tiba di alamat ini. Periksa kembali, swap tidak dapat dibatalkan.';
  }

  @override
  String swapRefundAddressNotice(String symbol, String network) {
    return 'Jika swap tidak dapat diselesaikan, $symbol Anda dikembalikan ke alamat ini di $network. Periksa kembali.';
  }

  @override
  String get swapSaveAddress => 'Simpan untuk swap berikutnya';

  @override
  String get swapContinue => 'Lanjutkan ke Swap';

  @override
  String get swapSavedAddressesTitle => 'Alamat Tersimpan';

  @override
  String get swapSavedAddressesEmpty => 'Belum ada alamat tersimpan';

  @override
  String get swapGetQuote => 'Minta Penawaran';

  @override
  String get swapReviewTotal => 'Jumlah total';

  @override
  String get swapReviewDepositFee => 'Biaya swap';

  @override
  String get swapReviewImpact => 'Dampak harga';

  @override
  String get swapReviewHighImpact => 'Dampak harga tinggi';

  @override
  String get swapReviewHighImpactBody =>
      'Kurs yang ditawarkan jauh di bawah kurs pasar. Periksa jumlah yang akan Anda terima sebelum melakukan swap.';

  @override
  String get swapReviewAdjust => 'Atur toleransi slippage';

  @override
  String swapSlippageRecommended(String percent) {
    return 'Disarankan $percent%';
  }

  @override
  String get swapReviewAnyway => 'Tetap swap';

  @override
  String get swapReviewAcknowledge => 'Saya memahami dampak harga dan menerima kurs ini.';

  @override
  String get swapReviewUndo => 'Urungkan';

  @override
  String swapReviewChanged(String percent, String amount) {
    return 'Toleransi slippage diatur ke $percent%. Anda dapat menerima paling sedikit $amount.';
  }

  @override
  String swapReviewChangedInput(String percent, String amount) {
    return 'Toleransi slippage diatur ke $percent%. Anda dapat membayar hingga $amount.';
  }

  @override
  String get swapReviewTitle => 'Tinjau Swap';

  @override
  String get swapYouPay => 'Anda bayar';

  @override
  String get swapYouReceive => 'Anda terima';

  @override
  String get swapReviewRecipient => 'Penerima';

  @override
  String get swapReviewNetworkFee => 'Biaya jaringan';

  @override
  String get swapReviewFeeUnavailable => 'Tidak tersedia';

  @override
  String get swapReviewFeeFailed => 'Tidak dapat mengambil biaya swap.';

  @override
  String swapReviewTolerance(String amount, String percent) {
    return 'Dengan toleransi slippage $percent%, Anda bisa menerima hingga $amount lebih sedikit.';
  }

  @override
  String get swapReviewGuaranteedMinimum => 'Minimum terjamin';

  @override
  String get swapReviewSwapFee => 'Biaya layanan (termasuk)';

  @override
  String get swapReviewWithdrawalFee => 'Biaya penarikan (termasuk)';

  @override
  String get swapReviewRefundFee => 'Biaya jika dikembalikan';

  @override
  String swapReviewUnusedRefunded(String amount, String percent) {
    return 'Pembayaran Anda mencakup $amount untuk toleransi slippage $percent%. Sisa yang tidak terpakai akan dikembalikan.';
  }

  @override
  String swapReviewInsufficient(String symbol) {
    return '$symbol tidak cukup untuk jumlah ini ditambah biaya swap.';
  }

  @override
  String get swapReviewPriceMoved => 'Harga berubah. Periksa jumlah baru dan konfirmasi lagi.';

  @override
  String get swapReviewConfirm => 'Konfirmasi swap';

  @override
  String get swapActivityOverdue => 'Belum selesai tepat waktu';

  @override
  String swapTooManyFollowed(int count) {
    return 'Paling banyak $count swap berjalan sekaligus. Tunggu salah satunya selesai.';
  }

  @override
  String swapActivityAmounts(String amountIn, String amountOut) {
    return '$amountIn → $amountOut';
  }

  @override
  String get swapInProgressTitle => 'Swap Sedang Berjalan';

  @override
  String get swapYourePaying => 'Anda membayar';

  @override
  String get swapYoureReceiving => 'Anda menerima';

  @override
  String swapStepDeposited(String symbol) {
    return '$symbol didepositkan';
  }

  @override
  String swapStepSent(String symbol) {
    return '$symbol terkirim';
  }

  @override
  String swapStepConfirming(String network) {
    return 'Mengonfirmasi di $network';
  }

  @override
  String get swapStepSwapping => 'Menukar';

  @override
  String swapStepSending(String symbol, String recipient) {
    return 'Mengirim $symbol ke $recipient';
  }

  @override
  String get swapProgressFooter =>
      'Biasanya beberapa menit. Anda boleh meninggalkan aplikasi, swap tetap berjalan. · via NEAR Intents';

  @override
  String get swapLiveBrand => 'Menukar';

  @override
  String get swapLiveBrandIdle => 'Tukar';

  @override
  String get swapLiveSubmitted => 'Swap diajukan';

  @override
  String swapLiveSettling(String network) {
    return 'Menyelesaikan di $network';
  }

  @override
  String get swapLiveSwapped => 'Tertukar';

  @override
  String get swapLiveFrom => 'Dari';

  @override
  String get swapLiveTo => 'Ke';

  @override
  String get swapLiveChain => 'Jaringan';

  @override
  String get swapLiveOpenToCheck => 'Buka Quantus untuk memeriksa';

  @override
  String get swapLiveAgo => 'lalu';

  @override
  String get swapLiveLeft => 'lagi';

  @override
  String get swapLiveMinute => 'mnt';

  @override
  String get swapLiveHour => 'jam';

  @override
  String get swapLiveOverdue => 'Butuh waktu lebih lama';

  @override
  String get swapLiveChannel => 'Progres swap';

  @override
  String get swapDetailsTitle => 'Detail Swap';

  @override
  String get swapDetailsRecipient => 'Alamat penerima';

  @override
  String get swapDetailsAmountSent => 'Jumlah dikirim';

  @override
  String get swapDetailsExpected => 'Perkiraan';

  @override
  String get swapDetailsDepositAddress => 'Alamat deposit';

  @override
  String get swapDetailsRequiredDeposit => 'Deposit yang diperlukan';

  @override
  String get swapDetailsDepositWindowEnds => 'Batas waktu deposit';

  @override
  String get swapDepositTitle => 'Kirim Deposit Anda';

  @override
  String get swapDepositSent => 'Sudah Saya Kirim';

  @override
  String get swapDetailsTransaction => 'Transaksi';

  @override
  String get swapCompleteTitle => 'Swap Selesai';

  @override
  String get swapCompleteReceived => 'Diterima';

  @override
  String get swapCompleteTo => 'Ke:';

  @override
  String get swapFailedTitle => 'Swap Gagal';

  @override
  String get swapRefundedLabel => 'Dikembalikan';

  @override
  String get swapYouPaid => 'Anda telah membayar';

  @override
  String get swapYouWereReceiving => 'Anda akan menerima';

  @override
  String swapRefundedBody(String amount, String destination, String symbol) {
    return 'Swap tidak dapat diselesaikan, jadi $amount Anda telah dikembalikan ke $destination, dikurangi biaya jaringan. $symbol tidak pernah dikirim.';
  }

  @override
  String swapDepositRefundReason(String reason) {
    return 'Alasan: $reason';
  }

  @override
  String swapDepositFailedBody(String address) {
    return 'Swap tidak selesai. Hubungi dukungan dan sebutkan alamat deposit ini: $address';
  }

  @override
  String get swapDepositIncompleteTitle => 'Deposit Terlalu Kecil';

  @override
  String get swapDepositIncompleteBody =>
      'Jumlah yang tiba kurang dari penawaran. Dana akan dikembalikan ke alamat refund Anda setelah tenggat waktu.';

  @override
  String get swapDepositExpiredTitle => 'Penawaran Kedaluwarsa';

  @override
  String get swapDepositExpiredBody =>
      'Tidak ada deposit yang tiba sebelum tenggat waktu. Jangan kirim dana ke alamat ini lagi. Minta penawaran baru untuk mencoba lagi.';

  @override
  String get swapStartNew => 'Mulai Swap Baru';

  @override
  String get swapDepositAddressCopied => 'Alamat deposit disalin ke clipboard';

  @override
  String swapDepositOnly(String symbol, String network) {
    return 'Kirim hanya $symbol di $network';
  }

  @override
  String swapDepositDeadline(String time) {
    return 'Kirim sebelum $time atau penawaran kedaluwarsa';
  }

  @override
  String get swapDepositMemo => 'Memo';

  @override
  String get swapDepositMemoCopied => 'Memo deposit disalin ke clipboard';

  @override
  String get swapDepositMemoNotice => 'Sertakan memo ini pada deposit Anda. Deposit tanpa memo tidak akan diproses.';

  @override
  String get swapRequestTimedOut => 'Permintaan melebihi batas waktu';

  @override
  String get swapUnexpectedError => 'Terjadi kesalahan. Coba lagi.';

  @override
  String get swapLiveQuoteNotSaved =>
      'Swap ini tidak dapat disimpan di perangkat ini, jadi tidak dimulai dan tidak ada yang dikirim. Kosongkan sebagian ruang penyimpanan di perangkat ini, lalu coba lagi. Jika masih terjadi, tutup lalu buka kembali aplikasi.';

  @override
  String swapProgressStatusUnavailable(String error) {
    return 'Status swap tidak dapat diperiksa saat ini: $error';
  }

  @override
  String get swapStopTracking => 'Berhenti melacak swap';

  @override
  String get swapStopTrackingConfirmTitle => 'Berhenti melacak swap ini?';

  @override
  String get swapStopTrackingConfirmBody =>
      'Swap tetap berjalan di NEAR Intents: dana tetap tiba, atau deposit dikembalikan. Dompet hanya berhenti mengikutinya.';

  @override
  String swapProgressOverdue(String refund) {
    return 'Swap ini belum selesai tepat waktu. Jika selesai nanti, dana tetap tiba, atau deposit dikembalikan ke $refund.';
  }

  @override
  String get componentQrScannerBack => 'Kembali';

  @override
  String get componentQrScannerTorch => 'Senter';

  @override
  String get componentQrScannerGallery => 'Galeri';

  @override
  String get componentQrScannerCameraUnavailable => 'Kamera tidak tersedia';

  @override
  String get componentQrScannerCameraDenied => 'Izinkan akses kamera di Pengaturan untuk memindai.';

  @override
  String get componentQrScannerNoCode => 'Tidak ada kode QR pada gambar';

  @override
  String get componentShare => 'Bagikan';

  @override
  String get componentAddressLabel => 'ALAMAT';

  @override
  String get componentCheckphraseLabel => 'CHECKPHRASE';

  @override
  String get componentCheckphraseCopied => 'Checkphrase disalin';

  @override
  String get componentNameFieldHint => 'Masukkan nama untuk akun Anda';

  @override
  String get componentAmountApproximatePrefix => '≈';

  @override
  String get commonLoading => 'Memuat...';

  @override
  String get commonCancel => 'Batal';

  @override
  String get commonCanceling => 'Membatalkan...';

  @override
  String commonAmountBalance(String balance, String symbol) {
    return '$balance $symbol';
  }

  @override
  String get commonContinue => 'Lanjutkan';

  @override
  String get commonDone => 'Selesai';

  @override
  String get commonClose => 'Tutup';

  @override
  String get commonBack => 'Kembali';

  @override
  String get commonSave => 'Simpan';

  @override
  String commonPercent(String percent) {
    return '$percent%';
  }

  @override
  String get commonContactSupport => 'Hubungi Dukungan';

  @override
  String get commonRetry => 'Coba Lagi';

  @override
  String get commonTryAgain => 'Coba Lagi';

  @override
  String get redeemCancel => 'Batal';

  @override
  String get redeemClose => 'Tutup';

  @override
  String get encryptedSendFeeLabel => 'Biaya transaksi';

  @override
  String encryptedSendAmountStep(String tokenSymbol) {
    return 'Gunakan kelipatan 0,01 $tokenSymbol';
  }

  @override
  String encryptedSendInsufficientWithPending(String amount, String tokenSymbol) {
    return 'Saldo Tidak Cukup ($amount $tokenSymbol tertunda)';
  }

  @override
  String encryptedSendMinimum(String tokenSymbol) {
    return 'Pengiriman terenkripsi minimal 0,1 $tokenSymbol';
  }

  @override
  String get encryptedSendProgressTitle => 'Mengirim Secara Privat...';

  @override
  String get encryptedSendFailedTitle => 'Pengiriman Gagal';

  @override
  String get encryptedSendCancelledTitle => 'Pengiriman Dibatalkan';

  @override
  String get encryptedSendingLabel => 'MENGIRIM';

  @override
  String get encryptedSendStepPreparing => 'Mempersiapkan';

  @override
  String get encryptedSendStepGathering => 'Mengumpulkan dana';

  @override
  String get encryptedSendStepSecuring => 'Mengamankan transaksi';

  @override
  String get encryptedSendStepGenerating => 'Membuat bukti';

  @override
  String get encryptedSendStepProving => 'Membangun bukti privasi';

  @override
  String get encryptedSendStepSubmitting => 'Mengirim ke chain';

  @override
  String get encryptedSendProgressFooter =>
      'Privasi membutuhkan waktu. Harap biarkan aplikasi tetap terbuka sampai transaksi selesai.';

  @override
  String encryptedSendCancelledPartial(String amount) {
    return '$amount sudah terkirim sebelum dibatalkan. Sisanya tetap berada di akun Anda.';
  }

  @override
  String get encryptedSendFundsSafeLabel => 'Dana Anda aman';

  @override
  String encryptedSendFundsSafeCaption(String account) {
    return 'Masih di $account. Tidak ada yang keluar dari dompet Anda.';
  }

  @override
  String get privateSendTitle => 'Kirim Privat';

  @override
  String get privateSendSubtitle => 'Menyembunyikan kaitan antara akun Anda dan penerima';

  @override
  String get encryptedSendNearIntentsTitle => 'Alamat NEAR Intents terdeteksi';

  @override
  String get encryptedSendNearIntentsDescription =>
      'Ini adalah alamat deposit NEAR Intents sekali pakai. Gunakan akun transparan untuk mengirim ke NEAR Intents.';

  @override
  String get encryptedSendNearIntentsButton => 'Tidak Bisa Kirim ke NEAR Intents';

  @override
  String get sendRecipientChecking => 'Memverifikasi Alamat…';

  @override
  String get sendRecipientCheckFailed => 'Tidak Bisa Memverifikasi Alamat';

  @override
  String get sendRecipientCheckFailedMessage => 'Alamat tidak dapat diverifikasi. Periksa koneksi Anda dan coba lagi.';

  @override
  String get encryptedSendPlanStale =>
      'Saldo terenkripsi Anda berubah saat meninjau. Silakan kembali dan masukkan jumlahnya lagi.';

  @override
  String get mainnetMigrationTitle => 'Quantus kini aktif di *mainnet*.';

  @override
  String get mainnetMigrationChecking => 'Testnet telah ditutup. Kami sedang memeriksa artinya untuk wallet ini.';

  @override
  String get mainnetMigrationReadingHistory => 'Membaca riwayat testnet';

  @override
  String mainnetMigrationBlocksMinedCount(int count) {
    final intl.NumberFormat countNumberFormat = intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$countString';
  }

  @override
  String get mainnetMigrationBlocksMined => 'Blok ditambang di testnet';

  @override
  String get mainnetMigrationMinerTitle => 'Simpan wallet ini.';

  @override
  String get mainnetMigrationMinerBody =>
      'Hadiah Anda aman. Hadiah terikat pada wallet ini dan tiba setelah peluncuran. Saldo Anda dimulai dari nol karena hadiah dihitung dari blok yang ditambang, bukan dari saldo testnet Anda.';

  @override
  String get mainnetMigrationNotMinedTitle => 'Tidak ada yang dibawa.';

  @override
  String mainnetMigrationNotMinedBody(String tokenSymbol) {
    return 'Saldo testnet Anda tetap di testnet. Koin itu hanya untuk pengujian, jadi wallet ini dimulai dari nol $tokenSymbol.';
  }

  @override
  String get mainnetMigrationUnreachableBadge => 'Tidak dapat diperiksa';

  @override
  String get mainnetMigrationUnreachableTitle => 'Kami tidak dapat memeriksa wallet ini.';

  @override
  String mainnetMigrationUnreachableBody(String tokenSymbol) {
    return 'Testnet tidak dapat dijangkau, jadi kami belum tahu apakah Anda menambang. Saldo Anda tetap dimulai dari nol $tokenSymbol.';
  }

  @override
  String get mainnetMigrationUnreachableRewards =>
      'Jika Anda menambang, hadiah Anda aman. Hadiah tetap terikat pada wallet ini, baik kami dapat memeriksanya hari ini maupun tidak.';

  @override
  String get mainnetMigrationKeepWallet => 'Simpan wallet ini';

  @override
  String get mainnetMigrationCreateWallet => 'Buat wallet baru';

  @override
  String get mainnetMigrationCreateDialogTitle => 'Buat wallet baru?';

  @override
  String get mainnetMigrationCreateDialogBody =>
      'Anda akan mendapat seed phrase baru untuk dicatat dan disimpan dengan aman. Wallet ini tetap ada di perangkat.';

  @override
  String get mainnetMigrationCreateDialogUncheckedTitle => 'Kami tidak dapat memeriksa wallet ini';

  @override
  String get mainnetMigrationCreateDialogUncheckedBody => 'Jadi kami tidak tahu apakah Anda menambang di testnet.';

  @override
  String get mainnetMigrationCreateDialogUncheckedAdvice =>
      'Jika Anda menambang, hadiah Anda terikat pada wallet ini. Sebaiknya simpan wallet ini dan coba lagi nanti.';

  @override
  String get mainnetMigrationCreateDialogConfirm => 'Buat wallet baru';

  @override
  String get mainnetMigrationCreateDialogCancel => 'Simpan wallet saya';

  @override
  String get mainnetMigrationAllSetBadge => 'Mainnet';

  @override
  String get mainnetMigrationAllSetTitle => 'Semua sudah siap.';

  @override
  String mainnetMigrationAllSetBody(String tokenSymbol) {
    return 'Mulai sekarang semuanya adalah uang sungguhan. Tambahkan $tokenSymbol kapan pun Anda siap.';
  }

  @override
  String mainnetMigrationGetTokens(String tokenSymbol) {
    return 'Dapatkan $tokenSymbol';
  }

  @override
  String get mainnetMigrationGoToWallet => 'Ke wallet';

  @override
  String mainnetMigrationSaveFailed(String error) {
    return 'Pilihan Anda tidak dapat disimpan: $error';
  }

  @override
  String get settingsSelectWalletSection => 'Wallets on the device';

  @override
  String get desktopMenuSettings => 'Pengaturan…';

  @override
  String get desktopMenuFile => 'Berkas';

  @override
  String get desktopMenuCloseWindow => 'Tutup Jendela';

  @override
  String get desktopMenuAccount => 'Akun';

  @override
  String get desktopMenuNewAccount => 'Akun Baru';

  @override
  String get desktopMenuView => 'Tampilan';

  @override
  String get desktopMenuHideSidebar => 'Sembunyikan Bar Samping';

  @override
  String get desktopMenuShowSidebar => 'Tampilkan Bar Samping';

  @override
  String get desktopMenuNextSidebarItem => 'Item Bar Samping Berikutnya';

  @override
  String get desktopMenuPreviousSidebarItem => 'Item Bar Samping Sebelumnya';

  @override
  String get desktopMenuRefresh => 'Segarkan';

  @override
  String get desktopMenuWindow => 'Jendela';

  @override
  String get desktopBootProtocol => '> PROTOKOL QUANTUS v1.0.0-gm';

  @override
  String desktopBootNistModule(String status) {
    return '> MODUL NIST FIPS 204 DIMUAT $status';
  }

  @override
  String desktopBootInitializing(String scheme) {
    return '> MENGINISIALISASI $scheme...';
  }

  @override
  String desktopBootSignatureScheme(String status) {
    return '> SKEMA TANDA TANGAN PASCA-KUANTUM $status';
  }

  @override
  String desktopBootZkEngine(String status) {
    return '> MESIN BUKTI ZK REKURSIF $status';
  }

  @override
  String desktopBootChladni(String status) {
    return '> VISUALISASI MEDAN CHLADNI $status';
  }

  @override
  String get desktopBootStatusOk => '[OK]';

  @override
  String get desktopBootStatusActive => 'AKTIF';

  @override
  String get desktopBootStatusReady => 'SIAP';

  @override
  String get desktopBootStatusLoading => 'MEMUAT';

  @override
  String get desktopWaveModeLabel => 'MODE GELOMBANG (m,n)';

  @override
  String get desktopWaveModeHint => 'GERAKKAN KURSOR UNTUK MENGGESER FREKUENSI';

  @override
  String get desktopWelcomeEyebrow => 'Uang Terenkripsi Aman Secara Kuantum';

  @override
  String get desktopWelcomeTitleLine1 => 'Uang yang tidak bisa';

  @override
  String get desktopWelcomeTitleLine2 => 'dipecahkan oleh komputer kuantum.';

  @override
  String get desktopWelcomeBody => 'Buat dompet baru, atau impor dompet yang sudah Anda miliki.';

  @override
  String get desktopWindowsHelloNeededBody =>
      'Atur Windows Hello terlebih dahulu: fitur ini menyegel seed phrase Anda.\nTambahkan PIN di Pengaturan › Akun › Opsi masuk, lalu kembali ke sini.';

  @override
  String get desktopWindowsHelloOpenSignInOptions => 'Buka Opsi Masuk';

  @override
  String get desktopWindowsHelloCheckAgain => 'Periksa Lagi';

  @override
  String get desktopWindowsHelloCancelledNotSaved => 'Windows Hello dibatalkan, jadi dompet tidak disimpan.';

  @override
  String get desktopWalletLockedEyebrow => 'Dompet terkunci';

  @override
  String get desktopWalletLockedTitle => 'Buka kunci dompet Anda.';

  @override
  String get desktopWalletLockedBody => 'Windows Hello menyegel seed phrase Anda di PC ini.';

  @override
  String get desktopWalletLockedUnlock => 'Buka Kunci';

  @override
  String get desktopWalletPasswordEyebrow => 'Kata sandi dompet';

  @override
  String get desktopWalletPasswordChooseHeadline => 'Segel seed phrase Anda.';

  @override
  String get desktopWalletPasswordChooseLede =>
      'Di Linux, aplikasi lain dapat membaca apa yang disimpan dompet di keyring. Kata sandi ini menyegel seed phrase, sehingga hanya Anda yang dapat membukanya.';

  @override
  String get desktopWalletPasswordTipAsked => 'Diminta sekali setiap kali dompet dibuka, dan untuk setiap pengiriman';

  @override
  String get desktopWalletPasswordTipNoRecovery => 'Kata sandi ini tidak dapat dipulihkan';

  @override
  String get desktopWalletPasswordTipForgot => 'Lupa? Hapus dompet, lalu impor seed phrase-nya';

  @override
  String get desktopWalletPasswordLabel => 'Kata sandi';

  @override
  String get desktopWalletPasswordRepeatLabel => 'Ketik sekali lagi';

  @override
  String get desktopWalletPasswordSuggestion => 'Gunakan minimal 8 karakter.';

  @override
  String get desktopWalletPasswordMismatch => 'Kedua kata sandi tidak sama.';

  @override
  String get desktopWalletPasswordCreateWallet => 'Buat Dompet';

  @override
  String get desktopWalletPasswordUnlockBody => 'Ketik kata sandi dompet untuk membuka seed phrase Anda.';

  @override
  String get desktopWalletPasswordHint => 'Kata sandi dompet';

  @override
  String get desktopWalletPasswordWrong => 'Itu bukan kata sandi dompet.';

  @override
  String get desktopWalletPasswordForgot => 'Lupa kata sandi?';

  @override
  String get desktopWalletPasswordRemoveTitle => 'Hapus Dompet Ini?';

  @override
  String get desktopWalletPasswordRemoveBody =>
      'Kata sandi dompet tidak dapat dipulihkan. Hapus dompet dari komputer ini, lalu impor lagi dengan seed phrase-nya dan pilih kata sandi baru. Tanpa seed phrase, dananya hilang.';

  @override
  String get desktopWalletPasswordPromptTitle => 'Kata Sandi Dompet';

  @override
  String get desktopWalletPasswordX11Notice =>
      'Sesi desktop ini menggunakan X11, tempat aplikasi apa pun dapat melihat apa yang Anda ketik. Masuk dengan sesi Wayland agar ketikan Anda hanya untuk aplikasi ini.';

  @override
  String get desktopWalletPasswordChangeTitle => 'Kata Sandi Dompet';

  @override
  String get desktopWalletPasswordChangeSubtitle => 'Ubah kata sandi yang menyegel seed phrase';

  @override
  String get desktopWalletPasswordCurrentLabel => 'Kata sandi saat ini';

  @override
  String get desktopWalletPasswordNewLabel => 'Kata sandi baru';

  @override
  String get desktopWalletPasswordChangeButton => 'Ubah Kata Sandi';

  @override
  String get desktopWalletPasswordChanged => 'Kata sandi dompet telah diubah.';

  @override
  String desktopWalletPasswordChangeFailed(String error) {
    return 'Kata sandi tidak diubah: $error. Kata sandi saat ini masih berlaku.';
  }

  @override
  String get desktopBalanceLabel => 'Saldo';

  @override
  String get desktopImportHeadline => 'Pulihkan dompet Anda.';

  @override
  String get desktopImportTipWordCount => '12 atau 24 kata';

  @override
  String get desktopImportTipSpaces => 'Dipisahkan dengan spasi';

  @override
  String get desktopImportTipPaste => 'Tempel seluruh frasa sekaligus';

  @override
  String get desktopImportPhraseLabel => 'Seed phrase';

  @override
  String get desktopImportPaste => 'Tempel';

  @override
  String desktopImportWordCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count kata');
    return '$_temp0';
  }

  @override
  String get desktopReceiveDepositAddressLabel => 'Alamat deposit';

  @override
  String get desktopReceiveEncryptedNotice =>
      'Alamat baru setelah alamat ini dibayar, sehingga deposit Anda tidak dapat dikaitkan satu sama lain.';

  @override
  String get desktopCopied => 'Disalin';

  @override
  String get desktopCheckphraseInfoTitle => 'Apa itu checkphrase?';

  @override
  String get desktopCheckphraseInfoBody =>
      'Lima kata yang dibuat dari alamat Anda. Alamat yang sama selalu menghasilkan kata-kata yang sama.';

  @override
  String get desktopCheckphraseInfoAdvice =>
      'Bacakan kata-kata ini kepada siapa pun yang membayar Anda. Jika layar mereka menampilkan kata-kata yang berbeda, alamat yang mereka miliki bukan milik Anda.';

  @override
  String get desktopCheckphraseInfoDone => 'Mengerti';

  @override
  String get desktopApprovalNeedsMacPassword => 'Atur kata sandi login untuk Mac ini agar dapat menggunakan fitur ini.';

  @override
  String get desktopApprovalNeedsWindowsHello => 'Atur Windows Hello agar dapat menggunakan fitur ini.';

  @override
  String get desktopPasswordPromptConfirm => 'Konfirmasi';

  @override
  String desktopApprovalFailed(String error) {
    return 'Tidak dapat meminta persetujuan: $error';
  }

  @override
  String get desktopRecoveryPhraseEyebrow => 'Sebelum Anda melihat';

  @override
  String get desktopResetEyebrow => 'Tidak dapat dibatalkan';

  @override
  String get desktopRecoveryPhraseHide => 'Sembunyikan';

  @override
  String get desktopRecoveryPhraseShow => 'Tampilkan';

  @override
  String get desktopRecoveryPhraseUnreadable => 'Seed phrase dompet ini tidak dapat dibaca.';

  @override
  String get desktopRecoveryPhraseCopyFailed => 'Tidak dapat menyalin seed phrase.';

  @override
  String get desktopSendAddressHint => 'Alamat Quantus';

  @override
  String get desktopSendAddressInvalid => 'Ini bukan alamat Quantus.';

  @override
  String get desktopSendAddressSelf => 'Anda tidak dapat mengirim ke akun yang Anda gunakan untuk mengirim.';

  @override
  String get desktopSendAvailable => 'Tersedia';

  @override
  String desktopSendAmountTooMuch(String amount) {
    return 'Melebihi $amount yang dapat Anda kirim.';
  }

  @override
  String get desktopSendAmountIn => 'Jumlah dalam';

  @override
  String desktopSendShare(int percent) {
    return '$percent%';
  }

  @override
  String desktopSendWorth(String worth) {
    return '≈ $worth';
  }

  @override
  String desktopSendWorthBelow(String smallest) {
    return '< $smallest';
  }

  @override
  String desktopSendWorthThen(String worth, String line) {
    return '$worth · $line';
  }

  @override
  String desktopSendWithWorth(String text, String worth) {
    return '$text ($worth)';
  }

  @override
  String get desktopSendCheckphrase => 'Checkphrase';

  @override
  String get desktopSendCheckphraseInfoBody =>
      'Lima kata yang dibuat dari alamat ini. Alamat yang sama selalu menghasilkan kata-kata yang sama.';

  @override
  String get desktopSendCheckphraseInfoAdvice =>
      'Cocokkan kata-kata ini dengan siapa pun yang Anda bayar. Jika layar mereka menampilkan kata-kata yang berbeda, alamat yang Anda miliki bukan milik mereka.';

  @override
  String get desktopSendTransactionFee => 'Biaya transaksi';

  @override
  String get desktopSendStatusStopped => '[BERHENTI]';

  @override
  String get desktopSendStatusFailed => '[GAGAL]';

  @override
  String get desktopSendReview => 'Tinjau';

  @override
  String get desktopSendYouPaid => 'Anda membayar';

  @override
  String get desktopSendSubmitted => 'Diajukan';

  @override
  String get desktopViewInExplorer => 'Lihat di Explorer';

  @override
  String desktopSendTransactionOf(int index, int count) {
    return 'Transaksi $index dari $count';
  }

  @override
  String get desktopAccountSwitchFailedTitle => 'Tidak dapat berpindah akun';

  @override
  String desktopAccountSwitchFailedMessage(String account, String error) {
    return '$account tidak dapat dijadikan akun aktif: $error';
  }

  @override
  String get settingsKeyboardShortcuts => 'Pintasan Keyboard';

  @override
  String get settingsKeyboardShortcutsSubtitle => 'Ubah tombol untuk membuka dan berpindah di dompet';

  @override
  String get desktopShortcutsToggleSidebar => 'Tampilkan atau Sembunyikan Bar Samping';

  @override
  String get desktopShortcutsAccounts => 'Buka akun 1 sampai 9';

  @override
  String get desktopShortcutsNone => 'Tidak ada';

  @override
  String get desktopShortcutsRecording => 'Ketik pintasan…';

  @override
  String get desktopShortcutsRecordingHint => 'Tekan tombol baru. Esc membatalkan; Delete menghapus pintasan.';

  @override
  String get desktopShortcutsNeedsModifierMac => 'Tahan Command, Option, atau Control bersama tombolnya.';

  @override
  String get desktopShortcutsNeedsModifierPc => 'Tahan Ctrl atau Alt bersama tombolnya.';

  @override
  String get desktopShortcutsSystemKey => 'Pintasan dengan tombol Windows atau Super milik sistem.';

  @override
  String get desktopShortcutsKeyNotForMenuBar => 'Bilah menu tidak dapat memakai tombol itu. Tekan tombol lain.';

  @override
  String get desktopShortcutsFixedNote => 'Pengaturan, Tutup Jendela, dan Keluar tetap memakai tombol sistem.';

  @override
  String get desktopShortcutsRestoreDefaults => 'Pulihkan Bawaan';

  @override
  String get desktopShortcutsUnreadable => 'Pintasan yang tersimpan tidak dapat dibaca, jadi pintasan bawaan dipakai.';

  @override
  String get desktopSystemQuit => 'Keluar';

  @override
  String get desktopSystemHide => 'Sembunyikan';

  @override
  String get desktopSystemHideOthers => 'Sembunyikan Lainnya';

  @override
  String get desktopSystemMinimize => 'Perkecil';

  @override
  String get desktopSystemFullScreen => 'Layar Penuh';

  @override
  String get desktopSystemCut => 'Potong';

  @override
  String get desktopSystemCopy => 'Salin';

  @override
  String get desktopSystemPaste => 'Tempel';

  @override
  String get desktopSystemSelectAll => 'Pilih Semua';

  @override
  String get desktopSystemUndo => 'Urungkan';

  @override
  String get desktopSystemRedo => 'Ulangi';

  @override
  String desktopShortcutsUsedBy(String command) {
    return 'Pintasan itu sudah dipakai oleh $command. Tekan tombol lain.';
  }

  @override
  String desktopShortcutsKeptFor(String command) {
    return 'Pintasan itu disediakan untuk $command. Tekan tombol lain.';
  }

  @override
  String desktopShortcutsModifierUsedBy(String command) {
    return 'Tombol itu akan bentrok dengan $command.';
  }

  @override
  String desktopShortcutsSaveFailed(String error) {
    return 'Pintasan tidak dapat disimpan: $error';
  }

  @override
  String get desktopProposeCost => 'Biaya pengajuan';

  @override
  String get desktopProposePaidBy => 'Dibayar oleh';

  @override
  String desktopProposeCostNotCovered(String account) {
    return '$account tidak memiliki cukup saldo untuk membayar biaya pengajuan.';
  }

  @override
  String get desktopProposeProposing => 'Mengajukan';

  @override
  String get desktopProposeProposedBy => 'Diajukan oleh';

  @override
  String get desktopProposeApprovalsNeeded => 'Persetujuan yang diperlukan';

  @override
  String get desktopProposeApprovals => 'Persetujuan';

  @override
  String desktopProposeCountOf(int count, int total) {
    return '$count dari $total';
  }

  @override
  String get desktopProposeExpires => 'Kedaluwarsa';

  @override
  String get desktopProposeDeposit => 'Deposit';

  @override
  String get desktopProposeFee => 'Biaya proposal';

  @override
  String get desktopProposePays => 'membayar';

  @override
  String get desktopProposePaid => 'telah membayar';

  @override
  String get desktopProposeSubmit => 'Kirim Proposal';

  @override
  String desktopProposeProposed(String amount) {
    return '$amount diajukan';
  }

  @override
  String get desktopProposeConfirming => 'Mengonfirmasi';

  @override
  String get desktopProposeNotConfirmed => 'Belum terkonfirmasi';

  @override
  String desktopProposeProposingAmount(String amount) {
    return 'Mengajukan $amount';
  }

  @override
  String get desktopProposeWaiting => 'Menunggu jaringan membuat proposal.';

  @override
  String get desktopProposalApproved => 'Disetujui';

  @override
  String get desktopProposalExpired => 'Telah kedaluwarsa';

  @override
  String get desktopProposalUnreadable =>
      'Dompet ini tidak dapat membaca apa yang akan dilakukan proposal ini, jadi proposal ini tidak dapat disetujui atau dijalankan di sini.';

  @override
  String get desktopProposalApproving => 'Menyetujui';

  @override
  String get desktopProposalExecuting => 'Menjalankan';

  @override
  String get desktopProposalCancelling => 'Membatalkan';

  @override
  String get desktopProposalSignsAs => 'Menandatangani sebagai';

  @override
  String get desktopProposalSignedAs => 'Ditandatangani sebagai';

  @override
  String get desktopProposalDepositRefunded => 'Deposit dikembalikan';

  @override
  String desktopProposalApprovalsChange(String before, String after) {
    return '$before → $after';
  }

  @override
  String desktopProposalApprovingTitle(String what) {
    return 'Menyetujui $what';
  }

  @override
  String desktopProposalApprovedTitle(String what) {
    return '$what disetujui';
  }

  @override
  String desktopProposalExecutingTitle(String what) {
    return 'Menjalankan $what';
  }

  @override
  String desktopProposalExecutedTitle(String what) {
    return '$what dijalankan';
  }

  @override
  String desktopProposalCancellingTitle(String what) {
    return 'Membatalkan $what';
  }

  @override
  String get desktopProposalCancelledTitle => 'Proposal dibatalkan';

  @override
  String get desktopProposalApprovalWaiting => 'Menunggu jaringan mencatat persetujuan Anda.';

  @override
  String get desktopProposalExecutionWaiting => 'Menunggu jaringan mencatat eksekusi Anda.';

  @override
  String get desktopProposalCancellationWaiting => 'Menunggu jaringan mencatat pembatalan Anda.';

  @override
  String get desktopProposalReadyToExecute =>
      'Proposal ini telah mendapat semua persetujuan yang diperlukan, dan dapat dijalankan.';

  @override
  String desktopProposalApprovalsNeeded(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Perlu $count persetujuan lagi.');
    return '$_temp0';
  }

  @override
  String get desktopProposalExecutedDone => 'Proposal telah dijalankan.';

  @override
  String get desktopProposalCancelledDone => 'Deposit Anda telah dikembalikan.';

  @override
  String get desktopProposalExecutedByAnother => 'Dijalankan oleh penanda tangan lain';

  @override
  String get desktopProposalExecutedByAnotherBody =>
      'Penanda tangan lain menjalankan proposal ini lebih dulu, jadi transaksi Anda tidak berhasil. Biaya jaringannya tetap dibayar.';

  @override
  String get desktopProposalExecutionFailed => 'Eksekusi gagal';

  @override
  String desktopProposalExecutionFailedTitle(String what) {
    return '$what tidak berhasil';
  }

  @override
  String get desktopProposalExecutionFailedBody =>
      'Proposal telah dijalankan, tetapi isi usulannya gagal di jaringan dan tidak berpengaruh apa pun. Biaya jaringannya tetap dibayar.';

  @override
  String get desktopFooterMainnet => 'Mainnet';

  @override
  String get desktopFooterTestnet => 'Testnet';

  @override
  String get desktopFooterOffline => 'Offline';

  @override
  String get desktopFooterSyncing => 'Menyinkronkan';

  @override
  String get desktopFooterSyncedJustNow => 'Baru saja disinkronkan';

  @override
  String desktopFooterSyncedMinutesAgo(int minutes) {
    return 'Disinkronkan $minutes mnt lalu';
  }

  @override
  String desktopFooterSyncedHoursAgo(int hours) {
    return 'Disinkronkan $hours jam lalu';
  }

  @override
  String desktopFooterSyncedDaysAgo(int days) {
    return 'Disinkronkan $days hari lalu';
  }

  @override
  String get desktopFooterSyncFailed => 'Gagal menyinkronkan';

  @override
  String desktopFooterBlock(String number) {
    return 'Blok $number';
  }

  @override
  String desktopFooterVersion(String version) {
    return 'Quantus Wallet $version';
  }

  @override
  String get desktopActivityInProgress => 'Sedang berlangsung';

  @override
  String get desktopActivityLoadFailed => 'Tidak dapat memuat aktivitas';

  @override
  String get desktopActivityEmptyReceive => 'Terima QTC ke akun ini dan transaksinya akan muncul di sini.';

  @override
  String get desktopActivityRefreshFailed => 'Tidak dapat memperbarui aktivitas';

  @override
  String get desktopMarksAddress => 'Alamat';

  @override
  String desktopMarksInProgress(int count) {
    return '$count sedang berlangsung';
  }

  @override
  String desktopMarksWaitingForSignature(int count) {
    return '$count menunggu tanda tangan Anda';
  }

  @override
  String desktopActivityRunsIn(String time) {
    return 'dalam $time';
  }

  @override
  String get desktopActivityTransaction => 'Transaksi';

  @override
  String get desktopActivityAmount => 'Jumlah';

  @override
  String get desktopActivityThreshold => 'Ambang batas';

  @override
  String get desktopActivitySigners => 'Penanda tangan';

  @override
  String get desktopActivityCreatedBy => 'Dibuat oleh';

  @override
  String get desktopActivityCreationFee => 'Biaya multisig';

  @override
  String get desktopAccountGetInfo => 'Lihat Info';

  @override
  String get desktopAccountCopyAddress => 'Salin Alamat';

  @override
  String get desktopAccountCopyInnerHash => 'Salin Inner Hash';

  @override
  String get desktopAccountRename => 'Ganti Nama…';

  @override
  String get desktopAccountShowRecoveryPhrase => 'Tampilkan Seed Phrase…';

  @override
  String get desktopAccountShowSigners => 'Tampilkan Penanda Tangan…';

  @override
  String get desktopAccountDisconnectAccount => 'Putuskan Akun…';

  @override
  String get desktopAccountDisconnectHardware => 'Putuskan Akun Perangkat Keras…';

  @override
  String get desktopAccountDisconnectMultisig => 'Putuskan Multisig…';

  @override
  String get desktopAccountAddressCopied => 'Alamat disalin';

  @override
  String get desktopAccountInnerHashCopied => 'Inner hash disalin';

  @override
  String desktopAccountCopyFailed(String error) {
    return 'Tidak dapat menyalin: $error';
  }

  @override
  String get desktopAccountInfoTitle => 'Info Akun';

  @override
  String get desktopMultisigInfoTitle => 'Info Multisig';

  @override
  String get desktopAccountInfoAccount => 'Akun';

  @override
  String get desktopAccountInfoMultisig => 'Multisig';

  @override
  String get desktopAccountInfoSigners => 'Penanda tangan';

  @override
  String get desktopAccountInfoThisDevice => 'Perangkat ini';

  @override
  String get desktopAccountInfoMiningRewards => 'Hadiah penambangan';

  @override
  String get desktopAccountInfoName => 'Nama';

  @override
  String get desktopAccountInfoNameSubtitle => 'Hanya ditampilkan di aplikasi ini';

  @override
  String get desktopAccountInfoThreshold => 'Ambang batas';

  @override
  String get desktopAccountInfoThresholdSubtitle => 'Tanda tangan yang dibutuhkan proposal sebelum dapat dijalankan';

  @override
  String desktopAccountInfoPhraseSubtitle(String wallet) {
    return 'Seed phrase $wallet, tempat akun ini berada';
  }

  @override
  String get desktopAccountInfoInnerHash => 'Inner Hash';

  @override
  String get desktopAccountInfoInnerHashCaption =>
      'Berikan ke penambang Anda sebagai --rewards-inner-hash, maka hadiah blok masuk ke akun ini.';

  @override
  String get desktopAccountInfoCreator => 'Pembuat';

  @override
  String get desktopAccountInfoYou => 'Anda';

  @override
  String get desktopAccountInfoDisconnectAccount => 'Putuskan Akun';

  @override
  String desktopAccountInfoDisconnectAccountSubtitle(String name, String wallet) {
    return 'Berhenti menampilkan $name di aplikasi ini; $wallet tetap menyimpan seed phrase-nya';
  }

  @override
  String desktopAccountInfoDisconnectWalletSubtitle(String name, String wallet) {
    return '$name adalah akun terakhir di $wallet, jadi dompet itu ikut dihapus';
  }

  @override
  String get desktopAccountInfoDisconnectHardware => 'Putuskan Akun Perangkat Keras';

  @override
  String desktopAccountInfoDisconnectHardwareSubtitle(String name) {
    return 'Berhenti menampilkan $name di aplikasi ini; perangkat Anda tetap menyimpan kuncinya';
  }

  @override
  String get desktopAccountInfoDisconnectMultisig => 'Putuskan Multisig';

  @override
  String desktopAccountInfoDisconnectMultisigSubtitle(String name) {
    return 'Berhenti menampilkan $name di aplikasi ini; multisig tetap ada di chain';
  }

  @override
  String get desktopDisconnectTitle => 'Putuskan';

  @override
  String desktopDisconnectHeadline(String name) {
    return 'Berhenti menampilkan $name?';
  }

  @override
  String get desktopDisconnectAccountEyebrow => 'Putuskan akun';

  @override
  String desktopDisconnectAccountLine1(String name) {
    return '$name keluar dari aplikasi ini; dananya tetap di blockchain';
  }

  @override
  String desktopDisconnectAccountLine2(String name, String wallet) {
    return '$wallet tetap menyimpan seed phrase-nya, jadi Anda dapat menambahkan $name lagi nanti';
  }

  @override
  String get desktopDisconnectHardwareEyebrow => 'Putuskan akun perangkat keras';

  @override
  String get desktopDisconnectHardwareLine2 =>
      'Dompet perangkat keras Anda tetap menyimpan kuncinya, jadi Anda dapat menghubungkannya lagi nanti';

  @override
  String get desktopDisconnectMultisigEyebrow => 'Putuskan multisig';

  @override
  String desktopDisconnectMultisigLine1(String name) {
    return '$name keluar dari aplikasi ini; multisig tetap ada di chain bersama penanda tangannya';
  }

  @override
  String get desktopDisconnectMultisigLine2 => 'Anda dapat menambahkannya lagi nanti';

  @override
  String desktopDisconnectWalletHeadline(String wallet) {
    return 'Ini menghapus $wallet';
  }

  @override
  String desktopDisconnectWalletLine1(String name, String wallet) {
    return '$name adalah akun terakhir di $wallet, jadi seluruh dompet ikut dihapus';
  }

  @override
  String desktopDisconnectWalletLine2(String wallet) {
    return 'Seed phrase $wallet akan dihapus dari perangkat ini';
  }

  @override
  String get desktopDisconnectWalletLine3 =>
      'Dananya tetap di blockchain, tetapi hanya frasa itu yang dapat memulihkannya';

  @override
  String desktopDisconnectWalletBackedUp(String wallet) {
    return 'Saya sudah mencadangkan seed phrase $wallet';
  }

  @override
  String desktopDisconnectWalletReason(String wallet) {
    return 'Hapus $wallet dan seed phrase-nya';
  }

  @override
  String desktopDisconnectWalletDeclined(String wallet) {
    return 'Menghapus $wallet memerlukan persetujuan Anda';
  }

  @override
  String desktopRecoveryPhraseWalletsSubtitle(int count) {
    return 'Lihat seed phrase dari setiap $count dompet Anda';
  }

  @override
  String get desktopRecoveryPhraseChooseWallet => 'Pilih dompet';

  @override
  String get desktopWalletRenameFailed => 'Tidak dapat mengganti nama dompet';

  @override
  String get desktopNotificationOpenAction => 'Buka';

  @override
  String desktopNotificationSentTitle(String amount) {
    return '$amount terkirim';
  }

  @override
  String desktopNotificationSentBody(String account) {
    return 'Dari $account';
  }

  @override
  String desktopNotificationReceivedTitle(String amount) {
    return '$amount diterima';
  }

  @override
  String desktopNotificationReceivedBody(String account) {
    return 'Di $account';
  }

  @override
  String desktopNotificationSwapBody(String amount, String foreignAmount, String network) {
    return '$amount untuk $foreignAmount di $network';
  }

  @override
  String desktopNotificationIncomingTitle(String amount) {
    return '$amount akan masuk';
  }

  @override
  String desktopNotificationIncomingBody(String account) {
    return 'Dijadwalkan masuk ke $account';
  }

  @override
  String get desktopNotificationSendNotConfirmedTitle => 'Pengiriman belum terkonfirmasi';

  @override
  String desktopNotificationSendNotConfirmedBody(String amount, String account) {
    return '$amount dari $account tidak terlihat di rantai tepat waktu. Mungkin gagal, atau hanya terlambat.';
  }

  @override
  String get desktopNotificationSendFailedTitle => 'Pengiriman gagal';

  @override
  String desktopNotificationSendFailedBody(String amount, String account) {
    return '$amount dari $account tidak terkirim.';
  }

  @override
  String get desktopNotificationProposalCreatedTitle => 'Proposal dibuat';

  @override
  String desktopNotificationProposalCreatedBody(String amount, String multisig) {
    return 'Kirim $amount dari $multisig';
  }

  @override
  String get desktopNotificationProposalNewTitle => 'Proposal baru';

  @override
  String desktopNotificationProposalSignedTitle(int count, int threshold) {
    return 'Proposal ditandatangani: $count dari $threshold';
  }

  @override
  String get desktopNotificationProposalReadyTitle => 'Proposal siap dieksekusi';

  @override
  String get desktopNotificationProposalExecutedTitle => 'Proposal dieksekusi';

  @override
  String get desktopNotificationProposalFailedTitle => 'Eksekusi proposal gagal';

  @override
  String get desktopNotificationProposalCancelledTitle => 'Proposal dibatalkan';

  @override
  String get desktopNotificationProposalRemovedTitle => 'Proposal dihapus';

  @override
  String desktopNotificationProposalOtherBody(String multisig) {
    return 'Di $multisig';
  }

  @override
  String get desktopNotificationProposalNotConfirmedTitle => 'Proposal belum terkonfirmasi';

  @override
  String desktopNotificationProposalNotConfirmedBody(String amount, String multisig) {
    return 'Proposal untuk mengirim $amount dari $multisig tidak terlihat di rantai tepat waktu.';
  }

  @override
  String get desktopNotificationOwnActionApprovedTitle => 'Proposal disetujui';

  @override
  String get desktopNotificationOwnActionApprovalNotConfirmedTitle => 'Persetujuan belum terkonfirmasi';

  @override
  String desktopNotificationOwnActionApprovalNotConfirmedBody(String multisig) {
    return 'Persetujuan Anda untuk proposal di $multisig tidak terlihat di rantai tepat waktu. Mungkin gagal, atau hanya terlambat.';
  }

  @override
  String get desktopNotificationOwnActionExecutionNotConfirmedTitle => 'Eksekusi belum terkonfirmasi';

  @override
  String desktopNotificationOwnActionExecutionNotConfirmedBody(String multisig) {
    return 'Eksekusi Anda untuk proposal di $multisig tidak terlihat di rantai tepat waktu. Mungkin gagal, atau hanya terlambat.';
  }

  @override
  String get desktopNotificationOwnActionCancellationNotConfirmedTitle => 'Pembatalan belum terkonfirmasi';

  @override
  String desktopNotificationOwnActionCancellationNotConfirmedBody(String multisig) {
    return 'Pembatalan Anda untuk proposal di $multisig tidak terlihat di rantai tepat waktu. Mungkin gagal, atau hanya terlambat.';
  }

  @override
  String get desktopNotificationOwnActionExecutedByAnotherTitle => 'Dieksekusi oleh penanda tangan lain';

  @override
  String desktopNotificationOwnActionExecutedByAnotherBody(String multisig) {
    return 'Penanda tangan lain mengeksekusi proposal di $multisig lebih dulu, jadi eksekusi Anda tidak berhasil. Biaya jaringannya tetap dibayar.';
  }

  @override
  String desktopWalletAccountCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count akun');
    return '$_temp0';
  }

  @override
  String get importWalletAlreadyAdded => 'Dompet ini sudah ada di aplikasi';

  @override
  String get desktopMenuImportWallet => 'Impor Dompet…';

  @override
  String get desktopImportFinding => 'Mencari akun dompet ini';

  @override
  String get importWalletFailed => 'Tidak dapat mengimpor dompet';

  @override
  String get desktopImportDone => 'Dompet diimpor';

  @override
  String get desktopMenuManageMultisigs => 'Kelola Multisig…';

  @override
  String get desktopManageMultisigsTitle => 'Kelola Multisig';

  @override
  String get desktopManageMultisigsLead =>
      'Multisig di chain dengan salah satu akun Anda sebagai penanda tangan. Mematikannya hanya menghapusnya dari aplikasi ini.';

  @override
  String get desktopManageMultisigsFinding => 'Mencari multisig Anda di chain';

  @override
  String desktopManageMultisigsSignsAs(String approvals, String name) {
    return '$approvals · Anda menandatangani sebagai $name';
  }

  @override
  String get desktopMenuCreateMultisig => 'Buat Multisig…';

  @override
  String get desktopCreateMultisigSigners => 'Penanda tangan';

  @override
  String get desktopCreateMultisigApprovalsNeeded => 'Persetujuan diperlukan';

  @override
  String get desktopCreateMultisigApprovals => 'Persetujuan';

  @override
  String desktopCreateMultisigApprovalsValue(int count, int total) {
    return '$count dari $total penanda tangan';
  }

  @override
  String get desktopCreateMultisigAddress => 'Alamat';

  @override
  String get desktopCreateMultisigCreationFee => 'Biaya pembuatan';

  @override
  String get desktopCreateMultisigRemoveSigner => 'Hapus penanda tangan';

  @override
  String desktopCreateMultisigPreviewFailed(String error) {
    return 'Tidak dapat menentukan alamat baru: $error';
  }

  @override
  String desktopCreateMultisigCantAfford(String name) {
    return '$name tidak dapat menutup biayanya';
  }

  @override
  String get desktopCreateMultisigDeclined => 'Membuat multisig ini memerlukan persetujuan Anda';

  @override
  String desktopCreateMultisigFailed(String error) {
    return 'Tidak dapat membuat multisig ini: $error';
  }

  @override
  String get desktopCreateMultisigTimedOut => 'Multisig belum terkonfirmasi';

  @override
  String get desktopMenuConnectColdWallet => 'Hubungkan Cold Wallet…';

  @override
  String get desktopColdWalletAddAccountTitle => 'Tambah Akun Cold Wallet';

  @override
  String get desktopColdWalletStepHold => 'Arahkan ke kamera ini';

  @override
  String get desktopColdWalletLooking => 'Mencari kode QR';

  @override
  String get desktopColdWalletNotAddress => 'Kode QR itu bukan alamat akun.';

  @override
  String get desktopColdWalletAlreadyAdded => 'Akun itu sudah ada di aplikasi ini.';

  @override
  String get desktopColdWalletConfirmTitle => 'Konfirmasi Alamat';

  @override
  String get desktopColdWalletConfirmBody => 'Pastikan ini sama dengan alamat di cold wallet Anda.';

  @override
  String get desktopColdWalletScanAgain => 'Pindai Lagi';

  @override
  String get desktopColdWalletConnect => 'Hubungkan';

  @override
  String get desktopColdWalletSaveFailed => 'Tidak dapat menghubungkan cold wallet ini';

  @override
  String get desktopCameraNoneTitle => 'Kamera tidak ditemukan';

  @override
  String get desktopCameraNoneBody => 'Hubungkan kamera ke komputer ini, lalu coba lagi.';

  @override
  String get desktopCameraPermissionTitle => 'Akses kamera nonaktif';

  @override
  String get desktopCameraPermissionMac => 'Izinkan Quantus Wallet di Privasi & Keamanan, Kamera.';

  @override
  String get desktopCameraPermissionWindows => 'Izinkan akses kamera di Privasi & keamanan, Kamera.';

  @override
  String get desktopCameraPermissionLinux => 'Pastikan pengguna Anda diizinkan memakai kamera.';

  @override
  String get desktopCameraOpenSettings => 'Buka Pengaturan Sistem';

  @override
  String get desktopCameraBusyTitle => 'Kamera sedang digunakan';

  @override
  String get desktopCameraBusyBody => 'Tutup aplikasi lain yang memakainya, lalu coba lagi.';

  @override
  String get desktopCameraUnsupportedTitle => 'Kamera ini tidak dapat digunakan';

  @override
  String get desktopCameraUnsupportedBody => 'Kamera ini tidak menyediakan format gambar yang dapat dibaca aplikasi.';

  @override
  String get desktopCameraMediaTitle => 'Dukungan kamera tidak tersedia';

  @override
  String get desktopCameraMediaBody => 'Pasang Media Feature Pack untuk Windows, lalu coba lagi.';

  @override
  String get desktopCameraStoppedTitle => 'Kamera berhenti';

  @override
  String get desktopCameraStoppedBody => 'Pastikan kamera terhubung, lalu coba lagi.';

  @override
  String get desktopCameraFailedTitle => 'Tidak dapat menggunakan kamera';

  @override
  String get desktopCameraFailedBody => 'Terjadi masalah pada kamera. Coba lagi.';

  @override
  String get settingsHelpDiscord => 'Discord';

  @override
  String get swapSaveAddressFailed => 'Tidak dapat menyimpan alamat.';

  @override
  String get commonSupportScamWarning =>
      'Tim dukungan tidak akan pernah mengirim DM lebih dulu atau meminta seed phrase Anda.';

  @override
  String desktopNotificationEncryptedSendFailedBody(String amount, String account) {
    return '$amount dari $account tidak selesai terkirim. Sebagian mungkin sudah terkirim.';
  }

  @override
  String get desktopSwapAwaitingDeposit => 'Menunggu deposit';

  @override
  String get desktopSwapWaitingForDeposit => 'Menunggu deposit Anda';

  @override
  String desktopSwapUntil(String time) {
    return 'hingga $time';
  }

  @override
  String get desktopSwapFor => 'Untuk';

  @override
  String desktopSwapAmountOnNetwork(String amount, String network) {
    return '$amount di $network';
  }

  @override
  String desktopSwapRecipientOn(String network) {
    return 'Penerima di $network';
  }

  @override
  String get desktopSwapTheRecipient => 'penerima';

  @override
  String desktopSwapSendAmount(String amount) {
    return 'Kirim $amount';
  }

  @override
  String get desktopSwapCancel => 'Batalkan Swap';

  @override
  String get desktopSwapViewDeposit => 'Lihat Deposit';

  @override
  String desktopSwapReceived(String amount) {
    return '$amount diterima';
  }

  @override
  String desktopSwapCompleteBody(String amount) {
    return 'Swap $amount Anda selesai.';
  }

  @override
  String get desktopSwapPoweredByNearIntents => 'Didukung oleh NEAR Intents';

  @override
  String desktopSwapRecipientAddressOn(String network) {
    return 'Alamat penerima di $network';
  }

  @override
  String desktopSwapRefundAddressOn(String network) {
    return 'Alamat refund di $network';
  }

  @override
  String desktopSwapSwappedPlusFee(String swapped, String fee) {
    return '$swapped ditukar ditambah biaya swap $fee';
  }

  @override
  String desktopSwapSwappedPlusTheFee(String swapped) {
    return '$swapped ditukar ditambah biaya swap';
  }

  @override
  String desktopSwapSentByYouOn(String network) {
    return 'Dikirim oleh Anda di $network, biayanya dibayar di sana';
  }

  @override
  String desktopSwapAtLeastAfterSlippage(String amount, String percent) {
    return 'Minimal $amount dengan toleransi slippage $percent%';
  }

  @override
  String get desktopSwapExactAmount => 'Jumlah tetap';

  @override
  String get desktopSwapRefundFeeIfFails => 'Biaya refund jika swap gagal';

  @override
  String desktopSwapAccountAvailable(String account, String amount) {
    return '$account · $amount tersedia';
  }

  @override
  String get desktopSwapLoadingTokens => 'Memuat token';

  @override
  String get desktopSwapRemoveSavedAddress => 'Hapus Alamat Tersimpan';

  @override
  String desktopSwapSavedAddressesUnavailable(String error) {
    return 'Alamat tersimpan tidak tersedia: $error';
  }

  @override
  String get desktopNotificationNotAllowed => 'Tidak diizinkan di Pengaturan Sistem';

  @override
  String get desktopNotificationOpenSystemSettings => 'Buka Pengaturan Sistem';

  @override
  String get desktopNotificationOpenSystemSettingsFailed => 'Tidak dapat membuka Pengaturan Sistem';

  @override
  String desktopNotificationUnavailable(String reason) {
    return 'Tidak tersedia: $reason';
  }

  @override
  String desktopStatusItemOpen(String appName) {
    return 'Buka $appName';
  }

  @override
  String desktopStatusItemQuit(String appName) {
    return 'Keluar dari $appName';
  }

  @override
  String desktopStatusItemSwap(int step, int count) {
    return 'Tukar $step/$count';
  }

  @override
  String desktopStatusItemSwapAndMore(int step, int count, int more) {
    return 'Tukar $step/$count +$more';
  }

  @override
  String desktopStatusItemSwapFor(String amount, String foreignAmount, String network) {
    return '$amount untuk $foreignAmount di $network';
  }

  @override
  String get desktopQuitPendingTitle => 'Transaksi Masih Berjalan';

  @override
  String get desktopQuitPendingBody =>
      'Keluar sekarang dapat membuat transaksi tidak selesai. Dompet dapat menyelesaikannya dulu, lalu keluar dengan sendirinya.';

  @override
  String get desktopQuitFinishFirst => 'Selesaikan, Lalu Keluar';

  @override
  String get desktopQuitNow => 'Keluar Sekarang';

  @override
  String get desktopKeystoneStepShow => 'Tampilkan';

  @override
  String get desktopKeystoneStepCheckAndScan => 'Periksa dan pindai kembali';

  @override
  String get desktopKeystoneOnColdWallet => 'Di cold wallet Anda';

  @override
  String get desktopKeystoneShowStepScan => 'Buka cold wallet Anda dan pilih Pindai.';

  @override
  String get desktopKeystoneShowStepHold => 'Arahkan ke kode QR ini sampai transaksinya muncul.';

  @override
  String get desktopKeystoneShowStepContinue => 'Lalu lanjutkan di sini.';

  @override
  String get desktopKeystoneCheckTitle => 'Periksa layar cold wallet Anda';

  @override
  String get desktopKeystoneCheckBody => 'Setujui di sana hanya jika layarnya menampilkan persis ini.';

  @override
  String get desktopKeystoneThen => 'Lalu';

  @override
  String get desktopKeystoneScanStepHold => 'Arahkan kode QR tanda tangannya ke kamera komputer ini.';

  @override
  String get desktopKeystoneScanStepKeep => 'Tahan di sana sampai semua bagian diterima.';

  @override
  String get desktopKeystoneRejectStep2Title => 'Jangan coba lagi dari komputer ini.';

  @override
  String get desktopKeystoneRejectStep3Body =>
      'Kunci tidak pernah meninggalkan perangkat. Pindah ke komputer tepercaya sebelum mengirim lagi.';

  @override
  String get desktopKeystoneRejectStep2Body =>
      'Jika komputer ini disusupi, mencoba ulang akan memberikan penyerang kesempatan lain.';

  @override
  String get desktopSidebarMultisigs => 'Multisig';

  @override
  String get desktopBackupReminderButton => 'Cadangkan…';

  @override
  String get desktopBackupReviewButton => 'Tinjau…';

  @override
  String get desktopRecoveryAlreadyBackedUp => 'Sudah Dicadangkan';

  @override
  String get desktopSidebarMoveUp => 'Pindah ke Atas';

  @override
  String get desktopSidebarMoveDown => 'Pindah ke Bawah';

  @override
  String get desktopMenuHelp => 'Bantuan';

  @override
  String get desktopMenuHelpSupport => 'Bantuan & Dukungan…';

  @override
  String get desktopMenuPrivacyPolicy => 'Kebijakan Privasi';

  @override
  String get desktopMenuWebsite => 'Situs Web Quantus';

  @override
  String get desktopMenuCheckForUpdates => 'Periksa Pembaruan…';

  @override
  String desktopMenuAbout(String app) {
    return 'Tentang $app';
  }

  @override
  String desktopSendRecentsCount(int count) {
    return 'Terbaru ($count)';
  }

  @override
  String desktopActivityBatches(int count) {
    return 'Batch ($count)';
  }

  @override
  String get desktopActivityBatchSent => 'Terkirim';

  @override
  String get desktopActivityBatchChange => 'Kembalian';

  @override
  String desktopActivityBatchInputs(int count) {
    return 'Input ($count)';
  }

  @override
  String get desktopMenuHideBalances => 'Sembunyikan Saldo';

  @override
  String get desktopMenuShowBalances => 'Tampilkan Saldo';

  @override
  String get desktopShortcutsToggleBalances => 'Tampilkan atau Sembunyikan Saldo';

  @override
  String get desktopAmountHidden => 'Disembunyikan';

  @override
  String get desktopMenuNewWallet => 'Dompet Baru';

  @override
  String get desktopNewWalletDone => 'Dompet dibuat';

  @override
  String get desktopNewWalletFailed => 'Tidak dapat membuat dompet';

  @override
  String get desktopWalletDisconnect => 'Putuskan Dompet…';

  @override
  String desktopDisconnectWalletAccounts(String wallet, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count akun $wallet keluar dari aplikasi ini',
    );
    return '$_temp0';
  }

  @override
  String get desktopNetworkGroup => 'Pengembang';

  @override
  String get desktopNetworkTitle => 'Jaringan';

  @override
  String get desktopNetworkCustom => 'Kustom';

  @override
  String get desktopNetworkTestnetName => 'Testnet Planck';

  @override
  String get desktopNetworkLineNetwork => 'JARINGAN';

  @override
  String get desktopNetworkLineRpc => 'RPC';

  @override
  String get desktopNetworkLineIndexer => 'INDEXER';

  @override
  String get desktopNetworkLineState => 'STATUS';

  @override
  String get desktopNetworkInUse => 'digunakan';

  @override
  String desktopNetworkNotInUse(String network) {
    return 'tidak digunakan · $network yang digunakan';
  }

  @override
  String get desktopNetworkRelaunchNote =>
      'Quantus akan ditutup dan dibuka kembali di jaringan yang Anda pilih. Dompet dan akun Anda tetap ada; multisig, aktivitas, dan swap disimpan terpisah untuk setiap jaringan.';

  @override
  String get desktopNetworkRelaunch => 'Buka Ulang';

  @override
  String desktopNetworkRelaunchOn(String network) {
    return 'Buka Ulang di $network';
  }

  @override
  String get desktopNetworkRpcUrl => 'URL RPC';

  @override
  String get desktopNetworkIndexerUrl => 'URL Indexer';

  @override
  String get desktopNetworkRpcUrlInvalid => 'Masukkan URL RPC, diawali http:// atau https://';

  @override
  String get desktopNetworkIndexerUrlInvalid => 'Masukkan URL indexer, diawali http:// atau https://';

  @override
  String desktopNetworkCheckNoAnswer(String host) {
    return 'tidak ada jawaban dari $host  [GAGAL]';
  }

  @override
  String desktopNetworkCheckNode(String chain, String block) {
    return '$chain · blok $block  [OK]';
  }

  @override
  String get desktopNetworkCheckIndexer => 'menjawab  [OK]';

  @override
  String get desktopNetworkNotChecked => 'belum diperiksa';

  @override
  String get desktopNetworkChecking => 'memeriksa…';

  @override
  String get desktopNetworkBusy => 'Masih ada proses yang berjalan. Buka ulang setelah selesai.';

  @override
  String desktopNetworkSaveFailed(String error) {
    return 'Tidak dapat menyimpan jaringan: $error';
  }

  @override
  String desktopNetworkRelaunchFailed(String network) {
    return '$network sudah disimpan, tetapi Quantus tidak dapat membuka ulang sendiri. Keluar lalu buka kembali.';
  }

  @override
  String desktopNetworkFooterCustom(String host) {
    return 'Kustom · $host';
  }

  @override
  String get swapSupportButton => 'Bantuan untuk swap ini';

  @override
  String get swapSupportSheetTitle => 'Bantuan Swap';

  @override
  String get swapSupportSheetIntro =>
      'Kami akan mengisi otomatis formulir dukungan 1Click dengan detail swap ini dan menyimpan salinannya di dukungan Quantus. Masukkan email Anda di layar berikutnya agar 1Click dapat membalas.';

  @override
  String get swapSupportNoteLabel => 'Apa yang terjadi? (opsional)';

  @override
  String get swapSupportNoteHint => 'Tambahkan detail tambahan tentang kendala yang dialami';

  @override
  String get swapSupportIncludedHeading => 'Detail yang disertakan';

  @override
  String get swapSupportSwapIdLabel => 'ID Swap 1Click';

  @override
  String get swapSupportSwapIdCopied => 'ID Swap 1Click disalin ke clipboard';

  @override
  String get swapSupportCorrelationIdLabel => 'ID Korelasi';

  @override
  String get swapSupportStatusLabel => 'Status';

  @override
  String get swapSupportContinue => 'Buka Dukungan 1Click';

  @override
  String get swapSupportCopyDepositHint =>
      'Salin ID Swap 1Click jika Anda juga ingin menempelkannya ke kolom Deposit address di formulir.';

  @override
  String get sealedKeyLockRequiredTitle => 'Atur kunci layar terlebih dahulu';

  @override
  String get sealedKeyLockRequiredBody =>
      'Aktifkan kode sandi atau kunci layar di pengaturan perangkat Anda, lalu kembali. Kunci penandatanganan hanya disimpan di balik kunci perangkat Anda.';

  @override
  String get sealedKeyCheckAgain => 'Periksa lagi';

  @override
  String get sealedKeySecurityCheckError =>
      'Tidak dapat memeriksa keamanan perangkat saat ini. Ketuk Periksa lagi untuk mencoba lagi.';

  @override
  String get sealedKeyMigrateAppBarTitle => 'Pembaruan Keamanan';

  @override
  String get sealedKeyMigrateTitle => 'Lindungi kunci penandatanganan Anda';

  @override
  String get sealedKeyMigrateBody =>
      'Pembaruan ini memindahkan kunci penandatanganan ke keamanan perangkat keras Anda sehingga setiap tanda tangan meminta konfirmasi bahwa itu Anda.';

  @override
  String get sealedKeyMigrateConfirmPrompt => 'Konfirmasi kunci penandatanganan Anda';

  @override
  String get sealedKeyMigrateCancelled => 'Dibatalkan. Ketuk Lanjutkan untuk menyelesaikan pembaruan ini.';

  @override
  String get sealedKeyMigrateFailed =>
      'Tidak dapat menyelesaikan pembaruan kunci penandatanganan Anda. Ketuk Lanjutkan untuk mencoba lagi.';

  @override
  String get sealedKeyLostAppBarTitle => 'Kunci penandatanganan dihapus';

  @override
  String get sealedKeyLostTitle => 'Pulihkan kunci Anda';

  @override
  String get sealedKeyLostBody =>
      'Perangkat ini menghapus kunci penandatanganan karena kunci layar dimatikan atau keamanan perangkat berubah. Akun dan dana Anda tetap aman. Masukkan frasa pemulihan Anda untuk mengembalikan kunci.';

  @override
  String get sealedKeyLostEnterPhrase => 'Masukkan Frasa Pemulihan';

  @override
  String get sealedKeyRestoreAppBarTitle => 'Pulihkan Kunci';

  @override
  String get sealedKeyRestoreDescription =>
      'Masukkan frasa pemulihan untuk dompet ini agar kunci penandatanganan dikembalikan.';

  @override
  String get sealedKeyRestoreWrongWallet => 'Frasa pemulihan ini milik dompet yang berbeda.';

  @override
  String get sealedKeyRestoreButton => 'Pulihkan Kunci';

  @override
  String get homeEncryptedSyncBanner => 'Aktivitas privat baru terdeteksi. Ketuk untuk menyinkronkan saldo.';

  @override
  String get homeEncryptedSyncPrompt => 'Sinkronkan saldo privat';
}
