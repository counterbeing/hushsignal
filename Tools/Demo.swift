// Run from the checkout with "swift Tools/Demo.swift". Requires ffmpeg.
// Every picture and sound here is synthesized, with no inputs from cameras.
import Foundation
import CoreGraphics

func color(_ hex: Int, _ a: Double = 1) -> CGColor {
    CGColor(red: Double(hex >> 16)/255, green: Double((hex >> 8) & 255)/255,
            blue: Double(hex & 255)/255, alpha: a)
}
func encoder(_ args: [String], input: Pipe? = nil) throws -> Process {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"] + args
    if let input { process.standardInput = input }
    try process.run()
    return process
}

let folder = "Hushsignal/Demo/"
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for name in ["harbor", "cove"] {
    let dusk = name == "cove"
    let file = folder + name
    let pipe = Pipe()
    let hz = dusk ? 660 : 440
    let period = dusk ? 3 : 4
    let bell = "aevalsrc=(0.003+0.086*exp(-2.3*mod(t,\(period)))*(1-exp(-45*mod(t,\(period)))))*(sin(2*PI*\(hz)*t)+0.25*sin(2*PI*\(hz)*2*t)):s=48000"
    let movie = try encoder(["-f","rawvideo","-pix_fmt","rgba","-s","640x360","-r","15","-i","pipe:0",
                             "-f","lavfi","-i",bell.replacingOccurrences(of: ",", with: "\\,"),
                             "-t","12","-map_metadata","-1","-c:v","libx264","-g","15","-bf","0","-pix_fmt","yuv420p",
                             "-crf","19","-c:a","aac","-b:a","80k","-movflags","+faststart",file+".mp4"], input: pipe)
    let space = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 2560,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // The raw RGBA rows sent to FFmpeg run from the top of the frame.
    ctx.translateBy(x: 0, y: 360)
    ctx.scaleBy(x: 1, y: -1)
    let sky = CGGradient(colorsSpace: space, colors: (dusk ? [color(0x243452),color(0xb58998),color(0xffc995)] :
        [color(0x669795),color(0xc7d9c1),color(0xffe2ad)]) as CFArray, locations: nil)!
    let light = dusk ? 207.0 : 426.0
    for frame in 0..<180 {
        let t = Double(frame) * .pi / 90
        ctx.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: 230), options: [.drawsAfterEndLocation])
        func disc(_ x: Double, _ y: Double, _ r: Double, _ tint: CGColor) {
            ctx.setFillColor(tint)
            ctx.fillEllipse(in: CGRect(x: x-r, y: y-r, width: r*2, height: r*2))
        }
        func line(_ x: Double, _ y: Double, _ dx: Double, _ dy: Double, _ tint: CGColor, _ width: Double) {
            ctx.setStrokeColor(tint)
            ctx.setLineCap(.round)
            ctx.setLineWidth(width)
            ctx.move(to: CGPoint(x:x,y:y))
            ctx.addLine(to: CGPoint(x:x+dx,y:y+dy))
            ctx.strokePath()
        }
        for i in 0..<37 where dusk {
            disc(Double(i*109 % 638),Double(i*83 % 101),1.1,color(0xfff6dc,0.52+0.35*cos(t+Double(i))))
        }
        let sy = dusk ? 108.0 : 144.0
        disc(light,sy,68,color(0xffedc2,0.12))
        disc(light,sy,50,color(0xffedc2,0.19))
        disc(light,sy,dusk ? 29 : 42,color(0xfff1cd))
        for i in 0..<6 {
            let n = Double(i)
            let x = (n*181 + t*760/(2*Double.pi)).truncatingRemainder(dividingBy:760)-60
            let y = 54+n*15
            line(x-32,y,65,0,color(0xffefd0,0.27),5)
            line(x-18,y-6,31,0,color(0xffefd0,0.24),3)
        }
        for i in 0..<3 {
            ctx.setFillColor(color((dusk ? [0x885f75,0x534c6b,0x2d354b] : [0x71988a,0x487b72,0x245451])[i]))
            ctx.move(to: CGPoint(x:0,y:231))
            for x in stride(from: 0, through: 640, by: 2) {
                let xx = Double(x)
                let h = sin(xx*0.012+Double(i)*1.7) * 28 + sin(xx*0.026+Double(i))*11
                let y = min(229, 164+Double(i)*22 + h + 33*exp(-pow((xx-light)/122,2)))
                ctx.addLine(to: CGPoint(x:xx,y:y))
            }
            ctx.addLine(to: CGPoint(x:640,y:231))
            ctx.fillPath()
        }
        ctx.setFillColor(color(dusk ? 0x2d4158 : 0x376f71))
        ctx.fill(CGRect(x:0,y:230,width:640,height:130))
        for i in 0..<110 {
            let n = Double(i)
            let x = Double(i*101 % 640) + sin(n+t*2)*12
            let y = 232 + Double(i*31 % 128) + 2*sin(t*3+n)
            line(x,y,Double(5+i%26),0,color(0xd4f2df,0.13+0.08*cos(t*2+n)),1.5)
        }
        for i in 0..<26 {
            let n = Double(i)
            let w = (8 + 1.85*n) * (1 + 0.4*sin(t*2+n))
            line(light-w*0.5+sin(t*3+n)*n*0.5,233+4*n,w,0,color(0xffe8b8,0.74-n/46),2.4)
        }
        let bx = (dusk ? 408.0 : 205.0) + sin(t)*26
        let by = 273+3*sin(t*4)
        line(bx-22,by,44,0,color(0x172d30),7)
        line(bx,by,0,-53,color(0x172d30),2.5)
        ctx.setFillColor(color(0xf5ebd5))
        ctx.move(to:CGPoint(x:bx+3,y:by-52))
        ctx.addLine(to:CGPoint(x:bx+3,y:by-7))
        ctx.addLine(to:CGPoint(x:bx+26,y:by-7))
        ctx.fillPath()
        ctx.setFillColor(color(dusk ? 0xec9168 : 0xefb459))
        ctx.move(to:CGPoint(x:bx-3,y:by-39))
        ctx.addLine(to:CGPoint(x:bx-3,y:by-7))
        ctx.addLine(to:CGPoint(x:bx-21,y:by-7))
        ctx.fillPath()
        try pipe.fileHandleForWriting.write(contentsOf: Data(bytes: ctx.data!, count: 640*360*4))
    }
    try pipe.fileHandleForWriting.close()
    movie.waitUntilExit()
    precondition(movie.terminationStatus == 0)
    for (track, suffix) in [("v","-picture.mp4"),("a","-sound.m4a")] {
        let part = try encoder(["-i",file+".mp4","-map","0:"+track,"-c","copy",
                                "-movflags","frag_every_frame+empty_moov+default_base_moof",file+suffix])
        part.waitUntilExit()
        precondition(part.terminationStatus == 0)
    }
}
