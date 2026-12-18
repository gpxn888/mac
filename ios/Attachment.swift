import Foundation

// A transfer must never pick up a new destination while a picker is open.
struct AttachmentTarget {
    let app:String
    let stamp:String
    let focus:String
    let generation:Int

    init?(app:String?,stamp:String,focus:String,generation:Int){
        guard let app,!stamp.isEmpty,!focus.isEmpty,!focus.hasPrefix("secure:") else{return nil}
        self.app=app;self.stamp=stamp;self.focus=focus;self.generation=generation
    }

    func request(app:String?,stamp:String,focus:String,generation:Int,token:String)->Row?{
        guard self.app==app,self.stamp==stamp,self.focus==focus,
              self.generation==generation,!token.isEmpty else{return nil}
        return ["cmd":"touch","id":self.app,"stamp":stamp,"kind":"pasteMac",
                "focus":focus,"pasteToken":token,"attachment":true]
    }
}
