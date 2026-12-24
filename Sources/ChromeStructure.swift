import AppKit

enum ChromeStructure {
    struct Row:Decodable {let node:Int,role:String,name:String,group:String,box:[Double]}
    struct Focus:Decodable {let node:Int,empty:Bool,box:[Double]}
    struct Page:Decodable {let window,viewport:[Double],zoom:Double,doc:String,rows:[Row];var focus:Focus?}
    struct Reply:Decodable {let page:Page?}
    static func scan(_ surface:DiveSurface)->[DualControl] {
        guard !Task.isCancelled,let data=NativeFrames.request(),
              let page=try? JSONDecoder().decode(Reply.self,from:data).page else{return []}
        return controls(page,on:surface)
    }
    static func focus(_ surface:DiveSurface)->EditorFocus? {
        guard let data=NativeFrames.request(),
              let page=try? JSONDecoder().decode(Reply.self,from:data).page else{return nil}
        return focus(page,on:surface)
    }
    static func focus(_ page:Page,on surface:DiveSurface)->EditorFocus? {
        guard let f=page.focus,f.node>0,let top=offset(page,on:surface) else{return nil}
        let b=f.box,v=page.viewport,r=surface.rect,z=page.zoom
        guard b.count==4,b[0]>=0,b[1]>=0,b[2]>=8,b[3]>=8,b[0]+b[2]<=v[0],b[1]+b[3]<=v[1] else{return nil}
        let box=CGRect(x:b[0]*z*1000/r.width,y:(top+b[1]*z)*1000/r.height,
                       width:b[2]*z*1000/r.width,height:b[3]*z*1000/r.height)
        return EditorFocus(surface:surface,box:box,empty:f.empty,documentNode:page.doc+"-"+String(f.node))
    }
    private static func offset(_ page:Page,on surface:DiveSurface)->Double? {
        let w=page.window,v=page.viewport,z=page.zoom,r=surface.rect
        guard w.count==4,v.count==2,page.rows.count<=96,!page.doc.isEmpty,(0.25...5).contains(z),
              surface.matches(CGRect(x:w[0],y:w[1],width:w[2],height:w[3])),
              abs(v[0]*z-r.width)<=2,v[1]>0 else{return nil}
        // Accept only a full-width, normally docked viewport. Side panels
        // and detached frames fall back to macOS accessibility.
        let top=r.height-v[1]*z
        return (-1...185).contains(top) ? top:nil
    }
    static func controls(_ page:Page,on surface:DiveSurface)->[DualControl] {
        guard let top=offset(page,on:surface) else{return []}
        let v=page.viewport,z=page.zoom,r=surface.rect
        return page.rows.compactMap{row in
            let b=row.box
            guard row.node>0,b.count==4,b[0]>=0,b[1]>=0,b[2]>=8,b[3]>=8,
                  b[0]+b[2]<=v[0],b[1]+b[3]<=v[1],DualControl.roles.contains(row.role),
                  DualControl.eligible(row.name) else{return nil}
            let box=CGRect(x:b[0]*z/r.width,y:(top+b[1]*z)/r.height,width:b[2]*z/r.width,height:b[3]*z/r.height)
            return DualControl(label:row.name,role:row.role,box:box,
                group:DualControl.eligible(row.group) ? row.group:"",source:"dom",identity:page.doc+"-"+String(row.node))
        }
    }
}
