import AppKit

enum ChromeStructure {
    struct Row:Decodable {let node:Int,role:String,name:String,group:String,box:[Double];var emptyEditor:Bool?}
    struct Focus:Decodable {let node:Int,empty:Bool,box:[Double];var search:Bool?}
    struct Page:Decodable {let window,viewport:[Double],zoom:Double,doc:String,rows:[Row];var focus:Focus?}
    struct Reply:Decodable {let page:Page?}

    // CSS pixels -> window points -> the same unit rectangle as an AX target.
    // Never trust a web document to describe its absolute screen position.
    private struct Projection {
        let viewport:CGSize,window:CGSize,origin:CGPoint,zoom:Double
        init?(_ page:Page,on surface:DiveSurface,webArea:()->CGRect?) {
            let w=page.window,v=page.viewport,z=page.zoom,r=surface.rect
            guard w.count==4,v.count==2,w.allSatisfy({$0.isFinite}),v.allSatisfy({$0.isFinite && $0>0}),
                  page.rows.count<=96,!page.doc.isEmpty,(0.25...5).contains(z),
                  w[2]>0,w[3]>0,r.width>0,r.height>0,
                  surface.matches(CGRect(x:w[0],y:w[1],width:w[2],height:w[3])) else{return nil}
            viewport=CGSize(width:v[0],height:v[1]);window=r.size;zoom=z
            let width=v[0]*z,height=v[1]*z,top=r.height-height
            if abs(width-r.width)<=2,(-1...185).contains(top) {
                origin=CGPoint(x:0,y:max(0,top))
                return
            }
            // A width delta alone cannot tell a left rail from a right rail.
            // The central hit must be inside one unambiguously large web area
            // in this window, with both dimensions agreeing at the current zoom.
            guard width>r.width/2+2,width<=r.width+2,height<=r.height+2,
                  let area=webArea(),area.width>0,area.height>0,
                  r.insetBy(dx:-2,dy:-2).contains(area),
                  area.contains(CGPoint(x:r.midX,y:r.midY)),
                  abs(area.width-width)<=2,abs(area.height-height)<=2 else{return nil}
            origin=CGPoint(x:area.minX-r.minX,y:area.minY-r.minY)
        }
        func project(_ b:[Double])->CGRect? {
            guard b.count==4,b.allSatisfy({$0.isFinite}),b[0]>=0,b[1]>=0,b[2]>=8,b[3]>=8,
                  b[0]+b[2]<=viewport.width,b[1]+b[3]<=viewport.height else{return nil}
            let raw=CGRect(x:(origin.x+b[0]*zoom)/window.width,y:(origin.y+b[1]*zoom)/window.height,
                           width:b[2]*zoom/window.width,height:b[3]*zoom/window.height)
            let clipped=raw.intersection(CGRect(x:0,y:0,width:1,height:1))
            guard !clipped.isEmpty,clipped.width*window.width>=4,clipped.height*window.height>=4 else{return nil}
            return clipped
        }
    }

    static func scan(_ surface:DiveSurface)->[DualControl] {
        guard !Task.isCancelled,let data=NativeFrames.request(),
              let page=try? JSONDecoder().decode(Reply.self,from:data).page else{return []}
        return controls(page,on:surface){DualControls.webArea(surface)}
    }
    static func focus(_ surface:DiveSurface)->EditorFocus? {
        guard !Task.isCancelled,let data=NativeFrames.request(),
              let page=try? JSONDecoder().decode(Reply.self,from:data).page else{return nil}
        return focus(page,on:surface){DualControls.webArea(surface)}
    }
    static func focus(_ page:Page,on surface:DiveSurface,webArea:()->CGRect? = {nil})->EditorFocus? {
        guard let f=page.focus,f.node>0,let projection=Projection(page,on:surface,webArea:webArea),
              let unit=projection.project(f.box) else{return nil}
        // Search focus can help ground input but must not authorize composing a draft.
        return EditorFocus(surface:surface,box:unit.applying(CGAffineTransform(scaleX:1000,y:1000)),
                           empty:f.search==true ? nil:f.empty,documentNode:page.doc+"-"+String(f.node))
    }
    static func controls(_ page:Page,on surface:DiveSurface,webArea:()->CGRect? = {nil})->[DualControl] {
        guard let projection=Projection(page,on:surface,webArea:webArea) else{return []}
        return page.rows.compactMap{row in
            guard row.node>0,row.node != page.focus?.node,let box=projection.project(row.box),
                  DualControl.roles.contains(row.role),DualControl.eligible(row.name) else{return nil}
            return DualControl(label:row.name,role:row.role,box:box,
                group:DualControl.eligible(row.group) ? row.group:"",source:"dom",identity:page.doc+"-"+String(row.node),
                emptyEditor:DualControl.editorRoles.contains(row.role) ? row.emptyEditor:nil)
        }
    }
}
