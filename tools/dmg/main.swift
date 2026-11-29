import Foundation

do {
    guard CommandLine.arguments.count == 3 else {
        throw DMGError.message("Usage: dmg-tool artwork OUTPUT_DIRECTORY | layout MOUNT_POINT")
    }
    let url = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    switch CommandLine.arguments[1] {
    case "artwork": try Artwork.render(to: url)
    case "layout": try FinderStore.write(to: url)
    default: throw DMGError.message("Unknown command: \(CommandLine.arguments[1])")
    }
} catch {
    fputs("error: \(error)\n", stderr)
    exit(1)
}
