import AppKit
let displays = [NSRect(x:0,y:0,width:1440,height:900),NSRect(x:-1600,y:-80,width:1600,height:900)]
var count = 0
for screen in displays {
    for x in [screen.minX,screen.midX,screen.maxX] {
        for top in [screen.minY + 240,screen.midY,screen.maxY] {
            let card = NSSize(width:256,height:180)
            let pet = NSRect(x:min(max(x-80,screen.minX),screen.maxX-160),
                             y:min(top-174,screen.maxY-card.height-175-8),width:160,height:174)
            let frame = PetPlacement.headFrame(size:card,pet:pet,visible:screen)
            precondition(screen.contains(frame))
            precondition(frame.minY >= pet.maxY)
            count += 1
        }
    }
}
print("Passed \(count) head-card positions, including corners, edges, and a negative-coordinate display.")
